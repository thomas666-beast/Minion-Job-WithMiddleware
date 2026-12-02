package Minion::Job::WithMiddleware;
use Mojo::Base 'Minion::Job', -signatures;
our $VERSION = '0.01';

use Exporter 'import';
our @EXPORT_OK = qw(without_overlapping rate_limit);

sub handle ($self, @args) { die 'Method handle not implemented by subclass' }

sub middleware ($self) { [] }

sub run ($self, @args) {
  my $next = sub { $self->handle(@args) };
  for my $mw (reverse @{$self->middleware}) {
    my $inner = $next;
    $next = sub { $mw->($self, $inner) };
  }
  return $next->();
}

sub without_overlapping (%o) {
  my $key     = $o{key} // die 'key required';
  my $expire  = $o{expire} // 3600;
  my $release = $o{release} // 30;
  return sub ($job, $next) {
    my $guard = $job->minion->guard("overlap:$key", $expire);
    return $job->retry({delay => $release}) unless $guard;
    return $next->();
  };
}

sub rate_limit (%o) {
  my $key     = $o{key}   // die 'key required';
  my $limit   = $o{limit} // die 'limit required';
  my $per     = $o{per}   // die 'per required';
  my $release = $o{release} // 30;
  return sub ($job, $next) {
    return $job->retry({delay => $release}) unless $job->minion->lock("rate:$key", $per, {limit => $limit});
    return $next->();
  };
}

1;

=encoding utf8

=head1 NAME

Minion::Job::WithMiddleware - Minion task classes with middleware

=head1 SYNOPSIS

  package MyApp::Task::SendReport;
  use Mojo::Base 'Minion::Job::WithMiddleware', -signatures;
  use Minion::Job::WithMiddleware qw(without_overlapping rate_limit);

  sub middleware ($self) {
    return [
      without_overlapping(key => 'report', release => 30),
      rate_limit(key => 'smtp', limit => 100, per => 3600),
    ];
  }

  sub handle ($self, @args) {
    ...
  }

  1;

  # Register like any other task class
  $minion->add_task(send_report => 'MyApp::Task::SendReport');

=head1 DESCRIPTION

L<Minion::Job::WithMiddleware> is a L<Minion::Job> subclass that runs a list of middleware around the real work of a
task. A middleware is a code reference that receives the job and a C<$next> callback. It can call C<$next> to
continue, return without calling it to skip the job, or call L<Minion::Job/"retry"> to release the job for later.
The first middleware in the list is the outermost one.

Note that custom task classes and L<Minion::Job/"run"> are marked as experimental by L<Minion>.

=head1 METHODS

=head2 handle

  $job->handle(@args);

The work of the task, meant to be overloaded in a subclass.

=head2 middleware

  my $list = $job->middleware;

Array reference of middleware, defaults to an empty array reference. Meant to be overloaded in a subclass.

=head2 run

  my $result = $job->run(@args);

Build the middleware chain around L</"handle"> and run it. There is usually no need to overload this method.

=head1 FUNCTIONS

The following functions can be imported on request.

=head2 without_overlapping

  my $mw = without_overlapping(key => 'report', expire => 3600, release => 30);

Allow only one job per C<key> at a time. Other jobs are released with a delay of C<release> seconds. The lock is
released when the job ends, or after C<expire> seconds at the latest.

=head2 rate_limit

  my $mw = rate_limit(key => 'smtp', limit => 100, per => 3600, release => 30);

Allow at most C<limit> job starts per C<per> seconds for a C<key>. Other jobs are released with a delay of C<release>
seconds.

=head1 SEE ALSO

L<Minion>, L<Minion::Job>, L<Mojolicious>.

=cut
