#!/usr/bin/env bash
# A throwaway PostgreSQL server for the integration tests of `hecate.postgresql`, from the binaries already on the machine
# (the runner images of ci.yml, or a developer's installation), with TLS from the test certificate of `net`.
#
#   tools/ci/postgresql-server.sh start <directory>   # creates the cluster under <directory> and starts it
#   tools/ci/postgresql-server.sh stop <directory>
#
# `start` prints the variables of the tests (`NAME=value` lines, ready for $GITHUB_ENV) on stdout, everything else goes
# to stderr. The server listens on localhost only, port 5433 (HECATE_POSTGRESQL_PORT). Not as root: PostgreSQL refuses.
# The password is new at each start: the server is only as open as the printed URLs.
# Run from anywhere in the checkout. Binaries: $PGBIN, else PATH, else the Debian or Homebrew locations; on macOS
# without any, `brew install postgresql@17`.
set -euo pipefail

action=${1:?usage: postgresql-server.sh start|stop <directory>}
directory=${2:?usage: postgresql-server.sh start|stop <directory>}
port=${HECATE_POSTGRESQL_PORT:-5433}
root=$(cd "$(dirname "$0")/../.." && pwd)

windows=false
case "$(uname -s)" in MINGW* | MSYS* | CYGWIN*) windows=true ;; esac
if $windows; then
  directory=$(cygpath -m "$directory")
  if [ -n "${PGBIN:-}" ]; then PGBIN=$(cygpath -u "$PGBIN"); fi
fi

find_bin() {
  if [ -n "${PGBIN:-}" ]; then echo "$PGBIN"; return; fi
  if command -v pg_ctl >/dev/null 2>&1; then dirname "$(command -v pg_ctl)"; return; fi
  local candidate found=""
  for candidate in /usr/lib/postgresql/*/bin /opt/homebrew/opt/postgresql@*/bin /usr/local/opt/postgresql@*/bin; do
    if [ -x "$candidate/pg_ctl" ]; then found="$found$candidate"$'\n'; fi
  done
  if [ -n "$found" ]; then printf '%s' "$found" | sort -V | tail -n 1; return; fi
  if [ "$(uname -s)" = Darwin ]; then
    brew install postgresql@17 >&2
    echo "$(brew --prefix postgresql@17)/bin"
    return
  fi
  echo "no PostgreSQL found: set PGBIN to the directory of pg_ctl" >&2
  return 1
}

bin=$(find_bin)
data="$directory/data"

if [ "$action" = stop ]; then
  "$bin/pg_ctl" -D "$data" -m fast stop >&2
  exit 0
fi
[ "$action" = start ] || { echo "unknown action: $action" >&2; exit 2; }

mkdir -p "$directory"
password=$(od -An -N16 -tx1 /dev/urandom | tr -d ' \n')
(umask 077; echo "$password" > "$directory/password")
"$bin/initdb" -D "$data" -U postgres --pwfile="$directory/password" --auth=scram-sha-256 -E UTF8 --no-locale >&2

cp "$root/packages/net/tests/fixtures/server.pem" "$root/packages/net/tests/fixtures/server.key" "$data/"
chmod 600 "$data/server.key"
# The default socket directory of a distribution is not writable by an ordinary user; Windows uses TCP only.
sockets="$directory"
if $windows; then sockets=""; fi
cat >> "$data/postgresql.conf" <<CONF
listen_addresses = 'localhost'
port = $port
unix_socket_directories = '$sockets'
unix_socket_permissions = 0700
ssl = on
ssl_cert_file = 'server.pem'
ssl_key_file = 'server.key'
CONF

# A role whose password the server asks in clear text, for the test of the refusal (the first matching line wins).
{ echo "host all cleartext 127.0.0.1/32 password"; cat "$data/pg_hba.conf"; } > "$data/pg_hba.new"
mv "$data/pg_hba.new" "$data/pg_hba.conf"

# The output is redirected: a server that kept the pipe of a CI step would keep the step running.
if ! "$bin/pg_ctl" -D "$data" -l "$directory/server.log" -w -t 60 start >/dev/null 2>&1; then
  echo "PostgreSQL did not start:" >&2
  cat "$directory/server.log" >&2
  exit 1
fi
"$bin/pg_ctl" --version >&2
PGPASSWORD="$password" "$bin/psql" -h 127.0.0.1 -p "$port" -U postgres -d postgres -v ON_ERROR_STOP=1 \
  <<SQL >&2
CREATE ROLE cleartext LOGIN PASSWORD '$password';
SQL

url="postgresql://postgres:$password@"
echo "HECATE_REQUIRE_POSTGRESQL=1"
echo "HECATE_POSTGRESQL_URL=${url}127.0.0.1:$port/postgres?sslmode=disable"
echo "HECATE_POSTGRESQL_TLS_URL=${url}localhost:$port/postgres?sslmode=require"
echo "HECATE_POSTGRESQL_CA_FILE=packages/net/tests/fixtures/ca.pem"
echo "HECATE_POSTGRESQL_CLEARTEXT_URL=postgresql://cleartext:$password@127.0.0.1:$port/postgres?sslmode=disable"
