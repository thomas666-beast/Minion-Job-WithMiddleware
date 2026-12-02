use Mojo::Base -strict, -signatures;
use Test::More;

plan skip_all => 'set TEST_ONLINE to enable this test' unless $ENV{TEST_ONLINE};

use lib 't/lib';
use Minion;
use Mojo::Pg;
use Example::Task::SendReport;

my $pg = Mojo::Pg->new($ENV{TEST_ONLINE});
$pg->db->query('drop schema if exists minion_real_test cascade');
$pg->db->query('create schema minion_real_test');
my $minion = Minion->new(Pg => $ENV{TEST_ONLINE});
$minion->backend->pg->search_path(['minion_real_test']);
$minion->add_task(send_report => 'Example::Task::SendReport');

sub fresh { $minion->reset({all => 1}); @Example::Task::SendReport::SENT = () }

subtest 'Normal run keeps arguments and notes' => sub {
  fresh();
  my $id = $minion->enqueue(send_report => ['a@example.com']);
  $minion->perform_jobs_in_foreground;
  is_deeply \@Example::Task::SendReport::SENT, ['a@example.com'], 'sent';
  my $info = $minion->job($id)->info;
  is $info->{state}, 'finished', 'finished';
  is $info->{notes}{sent_to}, 'a@example.com', 'note written by handle';
};

subtest 'Rate limit caps sends' => sub {
  fresh();
  $minion->enqueue(send_report => ["u$_\@example.com"]) for 1 .. 3;
  $minion->perform_jobs_in_foreground;
  is scalar(@Example::Task::SendReport::SENT), 2, 'only two sent';
  is $minion->stats->{inactive_jobs}, 1, 'third job released for later';
  is $minion->stats->{finished_jobs}, 2, 'two finished';
};

subtest 'Overlap blocks without using rate budget' => sub {
  fresh();
  my $guard = $minion->guard('overlap:report', 60);
  my $id    = $minion->enqueue(send_report => ['b@example.com']);
  $minion->perform_jobs_in_foreground;
  is scalar(@Example::Task::SendReport::SENT), 0, 'nothing sent while locked';
  is $minion->job($id)->info->{state}, 'inactive', 'released';
  undef $guard;
  $minion->job($id)->retry({delay => 0});
  $minion->perform_jobs_in_foreground;
  is_deeply \@Example::Task::SendReport::SENT, ['b@example.com'], 'sent after lock freed';
  ok $minion->lock('rate:smtp', 3600, {limit => 2}), 'rate budget had only one use';
};

subtest 'Failure releases the overlap lock' => sub {
  fresh();
  my $id = $minion->enqueue(send_report => ['c@example.com', {fail => 1}]);
  $minion->perform_jobs_in_foreground;
  my $info = $minion->job($id)->info;
  is $info->{state}, 'failed', 'failed';
  like $info->{result}, qr/SMTP down/, 'error kept';
  ok my $guard = $minion->guard('overlap:report', 60), 'lock free after failure';
};

$pg->db->query('drop schema minion_real_test cascade');
done_testing;
