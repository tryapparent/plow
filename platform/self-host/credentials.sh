set -eu
umask 077
for directory in /credentials/*; do
  password="$directory/password"
  if [ -e "$password" ]; then
    test -s "$password"
    continue
  fi
  temporary=$(mktemp "$directory/password.XXXXXX")
  trap 'rm -f "$temporary"' EXIT
  od -An -N32 -tx1 /dev/urandom | tr -d ' \n' > "$temporary"
  test "$(wc -c < "$temporary")" -eq 64
  chmod 0444 "$temporary"
  if ! ln "$temporary" "$password"; then
    test -s "$password"
  fi
  rm "$temporary"
  trap - EXIT
done
