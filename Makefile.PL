use 5.020;
use ExtUtils::MakeMaker;

WriteMakefile(
  NAME             => 'Minion::Job::WithMiddleware',
  VERSION_FROM     => 'lib/Minion/Job/WithMiddleware.pm',
  ABSTRACT_FROM    => 'lib/Minion/Job/WithMiddleware.pm',
  AUTHOR           => 'Thomas <selfworker112@mailfence.com>',
  LICENSE          => 'artistic_2',
  MIN_PERL_VERSION => '5.020',
  PREREQ_PM        => {'Minion' => 0, 'Mojolicious' => 0},
  TEST_REQUIRES    => {'Test::More' => 0},
  META_MERGE       => {
    'meta-spec' => {version => 2},
    resources   => {
      repository => {
        type => 'git',
        url  => 'https://github.com/thomas666-beast/Minion-Job-WithMiddleware.git',
        web  => 'https://github.com/thomas666-beast/Minion-Job-WithMiddleware',
      },
      bugtracker => {web => 'https://github.com/thomas666-beast/Minion-Job-WithMiddleware/issues'},
    },
  },
  test => {TESTS => 't/*.t'},
);
