# Minion::Job::WithMiddleware

Wrap [Minion](https://metacpan.org/pod/Minion) task classes in reusable middleware. Overlap protection, rate
limits and similar rules are written once and listed per task, so the task's own code only does the real work.

## Why

Minion already gives you `guard`, `lock` and `retry`. This module adds no new capability. It gives them a place to
live, so you don't copy the same lock-or-retry code into the `run` method of every task.

## Usage

```perl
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
  ...    # the real work
}

1;
```

Register it like any other task class:

```perl
$minion->add_task(send_report => 'MyApp::Task::SendReport');
```

## Built-in middleware

| Function              | Options                               | Behavior                                                       |
| --------------------- | ------------------------------------- | -------------------------------------------------------------- |
| `without_overlapping` | `key`, `expire` (3600), `release` (30) | One job per key at a time. Others are retried after `release`. |
| `rate_limit`          | `key`, `limit`, `per`, `release` (30)  | At most `limit` starts per `per` seconds. Others are retried.  |

Both use Minion's named locks. `without_overlapping` releases its lock as soon as the job ends, even if the job dies.
`rate_limit` keeps its lock until it expires, which is what makes it a rate limit.

## Writing your own

A middleware is a code reference that receives the job and a `$next` callback. It may do one of three things:

```perl
sub timing {
  return sub ($job, $next) {
    my $start = time;
    my $result = $next->();            # run the next layer, or the job itself
    $job->note(seconds => time - $start);
    return $result;
  };
}

sub only_on_weekdays {
  return sub ($job, $next) {
    return $job->retry({delay => 3600}) if (localtime) =~ /^$/;   # release the job[1]
    return $next->();
  };
}
```

- Call `$next->()` to continue.
- Return without calling it to skip the job.
- Call `$job->retry({delay => ...})` to release it for later.

The first middleware in the list is the outermost one and runs first.

## Notes and limits

- Only task classes are supported, not closure tasks.
- Custom task classes and `Minion::Job::run` are marked experimental by Minion and may change.
- A released job keeps its `attempts`. Releasing only increases the `retries` counter.
- Minion still emits the `finish` event for a job that a middleware released, because `execute` emits it after `run`
  returns. Don't rely on `finish` to mean the handler ran.
- Locks protect against concurrent runs only while their `expire` time has not passed. Set `expire` longer than your
  longest job.

## Testing

The tests need a PostgreSQL database and a Minion checkout or install:

TEST_ONLINE=postgresql://user@/test prove -l -r t/

Use `-I path/to/minion/lib` if Minion is not installed.

## License

Artistic License 2.0, the same as Minion.
