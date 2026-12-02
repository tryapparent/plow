set -euo pipefail

if [[ ! -v GIT_SSH_COMMAND && ! -v GIT_SSH && ! -v GIT_SSH_VARIANT ]] &&
  ! git config --get core.sshCommand >/dev/null; then
  export GIT_SSH_COMMAND='ssh -o ServerAliveInterval=30 -o ServerAliveCountMax=6'
fi

exec git push "$@"
