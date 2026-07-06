# Contributing

Thanks for taking the time to improve `clickhouse_dart`.

## Development Setup

Install the Dart SDK, then fetch dependencies:

```sh
dart pub get
```

Run static checks:

```sh
dart analyze lib test --fatal-infos
```

## Tests

Unit tests can run without ClickHouse:

```sh
dart test test/unit
```

Integration tests require a reachable ClickHouse native TCP server. A local
Docker container is the easiest setup:

```sh
docker run -d --name clickhouse-dart-test \
  -p 9000:9000 -p 8123:8123 \
  -e CLICKHOUSE_SKIP_USER_SETUP=1 \
  clickhouse/clickhouse-server:latest
```

Then run the full suite:

```sh
dart test
```

The integration harness reads:

- `CLICKHOUSE_HOST` defaults to `localhost`
- `CLICKHOUSE_PORT` defaults to `9000`
- `CLICKHOUSE_USERNAME` defaults to `default`
- `CLICKHOUSE_PASSWORD` defaults to an empty string
- `CLICKHOUSE_DATABASE` defaults to `default`

Integration tests intentionally fail when ClickHouse is unavailable.

## Coverage

CI enforces at least 90% line coverage over `lib/`.

```sh
dart pub global activate coverage
dart pub global run coverage:test_with_coverage --fail-under=90
awk -F: '/^LF:/{lf+=$2} /^LH:/{lh+=$2} END{printf "%.1f%%\n", lh * 100 / lf}' coverage/lcov.info
```

## Pull Requests

- Keep changes focused and avoid unrelated refactors.
- Add or update tests for behavior changes.
- Keep `dart analyze lib test --fatal-infos` clean.
- Use a Conventional Commit style PR title, for example `fix: handle nullable arrays`.

## Publishing

Publishing is not automatic until the package has been published manually once
on pub.dev and automated publishing is configured there. The repository only
runs `dart pub publish --dry-run` for now.
