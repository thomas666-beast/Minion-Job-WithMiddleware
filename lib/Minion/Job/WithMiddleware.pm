package Minion::Job::WithMiddleware;
use Mojo::Base 'Minion::Job', -signatures;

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
