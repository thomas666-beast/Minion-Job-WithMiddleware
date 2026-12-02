package Example::Task::SendReport;
use Mojo::Base 'Minion::Job::WithMiddleware', -signatures;
use Minion::Job::WithMiddleware qw(without_overlapping rate_limit);

our @SENT;

sub middleware ($self) {
  return [
    without_overlapping(key => 'report', expire => 300, release => 30),
    rate_limit(key => 'smtp', limit => 2, per => 3600, release => 30),
  ];
}

sub handle ($self, $to, $opts = {}) {
  die "SMTP down\n" if $opts->{fail};
  push @SENT, $to;
  $self->note(sent_to => $to);
}

1;
