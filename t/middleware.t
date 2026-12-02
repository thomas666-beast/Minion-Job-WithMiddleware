use Mojo::Base -strict, -signatures;
use Test::More;

plan skip_all => 'set TEST_ONLINE to enable this test' unless $ENV{TEST_ONLINE};

use Minion;
use Minion::Job::WithMiddleware;
use Mojo::Pg;

my @log;

package T::Order {
  use Mojo::Base 'Minion::Job::WithMiddleware', -signatures;
  sub middleware ($self) {
    [sub ($j, $n) { push @log, 'a-in'; my $r = $n->(); push @log, 'a-out'; $r },
     sub ($j, $n) { push @log, 'b-in'; my $r = $n->(); push @log, 'b-out'; $r }];
  }
  sub handle ($self, @args) { push @log, "handle:@args" }
}

package T::Skip {
  use Mojo::Base 'Minion::Job::WithMiddleware', -signatures;
  sub middleware ($self) { [sub ($j, $n) { push @log, 'skipped'; return }] }
  sub handle ($self, @args) { push @log, 'handle' }
}

package T::Overlap {
  use Mojo::Base 'Minion::Job::WithMiddleware', -signatures;
  sub middleware ($self) { [Minion::Job::WithMiddleware::without_overlapping(key => 'x', release => 30)] }
  sub handle ($self, @args) { push @log, 'overlap-ran' }
}

package T::Rate {
  use Mojo::Base 'Minion::Job::WithMiddleware', -signatures;
  sub middleware ($self) { [Minion::Job::WithMiddleware::rate_limit(key => 'r', limit => 2, per => 60)] }
  sub handle ($self, @args) { push @log, 'rate-ran' }
}

package T::Boom {
  use Mojo::Base 'Minion::Job::WithMiddleware', -signatures;
  sub middleware ($self) { [Minion::Job::WithMiddleware::without_overlapping(key => 'boom')] }
  sub handle ($self, @args) { die "boom!\n" }
}

package T::Plain {
  use Mojo::Base 'Minion::Job::WithMiddleware', -signatures;
  sub handle ($self, @args) { push @log, \@args }
}

package main;

my $pg = Mojo::Pg->new($ENV{TEST_ONLINE});
$pg->db->query('drop schema if exists minion_middleware_test cascade');
$pg->db->query('create schema minion_middleware_test');
my $minion = Minion->new(Pg => $ENV{TEST_ONLINE});
$minion->backend->pg->search_path(['minion_middleware_test']);
$minion->reset({all => 1});

$minion->add_task(order   => 'T::Order');
$minion->add_task(skip    => 'T::Skip');
$minion->add_task(overlap => 'T::Overlap');
$minion->add_task(rate    => 'T::Rate');
$minion->add_task(boom    => 'T::Boom');
$minion->add_task(plain   => 'T::Plain');

subtest 'Order' => sub {
  @log = ();
  $minion->enqueue(order => [1]);
  $minion->perform_jobs_in_foreground;
  is_deeply \@log, [qw(a-in b-in handle:1 b-out a-out)], 'first middleware is outermost';
};

subtest 'Short-circuit' => sub {
  @log = ();
  $minion->enqueue('skip');
  $minion->perform_jobs_in_foreground;
  is_deeply \@log, ['skipped'], 'handle not called';
};

subtest 'Overlap' => sub {
  @log = ();
  my $guard = $minion->guard('overlap:x', 60);
  my $id    = $minion->enqueue('overlap');
  $minion->perform_jobs_in_foreground;
  is_deeply \@log, [], 'handle not called while locked';
  my $info = $minion->job($id)->info;
  is $info->{state}, 'inactive', 'released';
  is $info->{retries}, 1, 'retried once';
  is $info->{attempts}, 1, 'attempts not consumed';
  undef $guard;
  $minion->job($id)->retry({delay => 0});
  $minion->perform_jobs_in_foreground;
  is_deeply \@log, ['overlap-ran'], 'runs once lock is free';
  is $minion->job($id)->info->{state}, 'finished', 'finished';
};

subtest 'Exception in handle' => sub {
  my $id = $minion->enqueue('boom');
  $minion->perform_jobs_in_foreground;
  my $info = $minion->job($id)->info;
  is $info->{state}, 'failed', 'job failed';
  like $info->{result}, qr/boom!/, 'right error';
  ok my $guard = $minion->guard('overlap:boom', 60), 'lock was released';
  undef $guard;
  ok $minion->job($id)->remove, 'job removed';
};

subtest 'No middleware and arguments' => sub {
  @log = ();
  my $id = $minion->enqueue('plain', [1, 'two', {three => 3}]);
  $minion->perform_jobs_in_foreground;
  is_deeply \@log, [[1, 'two', {three => 3}]], 'arguments reach handle unchanged';
  is $minion->job($id)->info->{state}, 'finished', 'finished';
};

subtest 'Finish event after release' => sub {
  my $finish = 0;
  my $cb = $minion->on(
    worker => sub ($minion, $worker) {
      $worker->on(dequeue => sub ($worker, $job) { $job->on(finish => sub { $finish++ }) });
    }
  );
  my $guard = $minion->guard('overlap:x', 60);
  my $id    = $minion->enqueue('overlap');
  $minion->perform_jobs_in_foreground;
  is $minion->job($id)->info->{state}, 'inactive', 'job was released';
  is $finish, 1, 'finish event is still emitted';
  undef $guard;
  $minion->unsubscribe(worker => $cb);
  ok $minion->job($id)->remove, 'job removed';
};

subtest 'Rate limit' => sub {
  @log = ();
  $minion->enqueue('rate') for 1 .. 3;
  $minion->perform_jobs_in_foreground;
  is scalar(@log), 2, 'two ran';
  is $minion->stats->{inactive_jobs}, 1, 'one released';
};

$pg->db->query('drop schema minion_middleware_test cascade');
done_testing;
