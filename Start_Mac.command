#!/bin/zsh
# Isolated, persistent local demo. Requires the Oracle macOS MySQL package.
set -eu
umask 077
cd "${0:A:h}/Part4"
export DB_NAME=retail_p4_mac DB_USER=root DB_PASSWORD='' DB_HOST=localhost
export P4_LAKE="$PWD/state/$DB_NAME"
export PORT="${PORT:-5050}"
mysql_home=/usr/local/mysql
if [[ ! -x "$mysql_home/bin/mysqld" ]]; then
  echo "MySQL Server was not found in /usr/local/mysql. See README.md." >&2
  exit 1
fi
if [[ -n "${DEMO_PYTHON:-}" ]]; then
  py="$DEMO_PYTHON"
else
  if [[ ! -x .venv/bin/python ]]; then
    if command -v python3.12 >/dev/null; then
      python3.12 -m venv .venv
    else
      echo "Install Python 3.12 or set DEMO_PYTHON to a prepared Python environment." >&2
      exit 1
    fi
  fi
  py="$PWD/.venv/bin/python"
  if ! cmp -s requirements.txt .venv/installed.txt; then
    "$py" -m pip install -r requirements.txt
    cp requirements.txt .venv/installed.txt
  fi
fi
datadir="$PWD/state/mac-instance"
mkdir -p "$datadir"
chmod 700 "$datadir"
if [[ ! -d "$datadir/mysql" ]]; then
  "$mysql_home/bin/mysqld" --no-defaults --initialize-insecure --basedir="$mysql_home" \
    --datadir="$datadir" --lower-case-table-names=2 --log-error="$datadir/server.log"
fi
private_dir="$(mktemp -d /private/tmp/retail-p4.XXXXXXXX)"
export DB_SOCKET="$private_dir/demo.sock"
server_pid=''
finish_demo() {
  if [[ -n "$server_pid" ]] && kill -0 "$server_pid" 2>/dev/null; then
    "$mysql_home/bin/mysqladmin" --no-defaults --user=root --socket="$DB_SOCKET" shutdown 2>/dev/null || kill -TERM "$server_pid" 2>/dev/null || true
    wait "$server_pid" || true
  fi
  rmdir "$private_dir" 2>/dev/null || true
}
trap finish_demo EXIT
"$mysql_home/bin/mysqld" --no-defaults --basedir="$mysql_home" --datadir="$datadir" \
  --lower-case-table-names=2 --skip-networking --mysqlx=OFF --skip-log-bin \
  --socket="$DB_SOCKET" --pid-file="$datadir/local.pid" --log-error="$datadir/server.log" &
server_pid=$!
for i in {1..60}; do
  if "$mysql_home/bin/mysqladmin" --no-defaults --user=root --socket="$DB_SOCKET" ping >/dev/null 2>&1; then break; fi
  if ! kill -0 "$server_pid" 2>/dev/null; then echo "See $datadir/server.log"; exit 1; fi
  sleep 1
done
"$mysql_home/bin/mysqladmin" --no-defaults --user=root --socket="$DB_SOCKET" ping
if [[ ! -d "$datadir/$DB_NAME" ]]; then "$py" init_db.py; fi
if [[ "${1:-}" == "--check" ]]; then
  "$py" -c 'from app import app; client=app.test_client(); assert all(client.get(u).status_code==200 for u in ("/","/desk","/intake","/orders","/runs")); print("All five demo pages loaded.")'
else
  echo "Visit http://127.0.0.1:$PORT/ in your browser. Press Control-C to stop."
  "$py" app.py
fi
