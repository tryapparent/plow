import argparse
import json
import os
from pathlib import Path
import re
import select
import signal
import socket
import stat
import struct
import subprocess
import sys


GRAFANA = "plow-grafana-grafana-1"
SO_PEERPIDFD = getattr(socket, "SO_PEERPIDFD", 77)
UID = os.getuid()
USER_SCOPE = f"/user.slice/user-{UID}.slice/user@{UID}.service"
CONTAINER_SCOPE = re.compile(rf"{re.escape(USER_SCOPE)}/user.slice/docker-([0-9a-f]{{64}})\.scope")


def docker(*args, timeout=15):
    return subprocess.check_output(["docker", *args], text=True, timeout=timeout)


def inspect(name):
    return json.loads(docker("container", "inspect", name))[0]


def check(condition, message):
    if not condition:
        raise ValueError(message)


def mount(container, target):
    return next(item for item in container["Mounts"] if item["Destination"] == target)


def compose_service(container, project, service, volume, target):
    expected = {"project": project, "service": service, "oneoff": "False", "container-number": "1"}
    labels = container["Config"]["Labels"]
    check(all(labels.get(f"com.docker.compose.{key}") == value for key, value in expected.items()),
          f"Unexpected Compose identity for {project}/{service}")
    state_volume = mount(container, target)
    check(state_volume["Type"] == "volume" and state_volume["Name"] == f"{project}_{volume}",
          f"Unexpected state volume for {project}/{service}")
    return labels


def rootless_systemd():
    endpoint = f"unix:///run/user/{UID}/docker.sock"
    check(os.environ.get("DOCKER_HOST", endpoint) == endpoint
          and docker("context", "inspect", "--format", "{{.Endpoints.docker.Host}}").strip() == endpoint,
          "Recovery requires the local rootless Docker socket")
    info = json.loads(docker("info", "--format", "{{json .}}"))
    check(info["CgroupDriver"] == "systemd" and "name=rootless" in info["SecurityOptions"],
          "Recovery requires the existing rootless Docker systemd context")


def duplicate_start(state):
    error = state.get("Error", "")
    return (state["Status"] == "exited" and state["Pid"] == 0
            and "OCI runtime create failed: runc create failed:" in error
            and error.endswith(": container with given ID already exists"))


def restart_enabled(container):
    return container["HostConfig"]["RestartPolicy"]["Name"] == "unless-stopped"


def restore_dependency(release, project, service, volume, target):
    name = f"{project}-{service}-1"
    container = inspect(name)
    labels = compose_service(container, project, service, volume, target)
    state = container["State"]
    if state["Status"] == "running" and (service != "postgres" or state.get("Health", {}).get("Status") == "healthy"):
        return
    check(duplicate_start(state) and restart_enabled(container),
          f"{name} is unavailable outside the duplicate-ID recovery case")
    rootless_systemd()
    container_id = container["Id"]
    check(re.fullmatch(r"[0-9a-f]{64}", container_id), "Unexpected Docker container ID")
    scope = Path(f"/sys/fs/cgroup{USER_SCOPE}/user.slice/docker-{container_id}.scope/cgroup.events")
    if scope.exists():
        check("populated 0" in scope.read_text().splitlines(), f"Old Docker scope for {name} still has processes")

    args = ["compose", "-p", project]
    if service == "postgres":
        config = Path(labels["com.docker.compose.project.config_files"])
        load_releases = Path.home() / ".local/share/plow/load/releases"
        parts = config.relative_to(load_releases).parts
        check(len(parts) == 5 and re.fullmatch(r"[0-9a-f]{40}", parts[0])
              and parts[1:] == ("load", "enablement", "deploy", "compose.yaml"),
              "PostgreSQL Compose input is outside the retained Load release layout")
        args.extend(["--env-file", str(Path.home() / ".config/plow/load/compose.env"), "-f", str(config)])
    else:
        args.extend(["-f", str(release / "platform/legacy/compose.yaml")])
    config = json.loads(docker(*args, "config", "--format", "json"))
    spec = config["services"][service]
    check(spec["image"] == container["Config"]["Image"]
          and spec["restart"] == "unless-stopped"
          and any(item["type"] == "volume" and item["source"] == volume and item["target"] == target
                  for item in spec["volumes"])
          and config["volumes"][volume]["name"] == f"{project}_{volume}",
          f"Compose recovery would change image or storage for {name}")
    check(docker("volume", "inspect", "--format", "{{.Name}}", f"{project}_{volume}").strip() == f"{project}_{volume}",
          f"The existing state volume for {name} is missing")
    latest = inspect(name)
    check(latest["Id"] == container_id and latest["State"] == state and restart_enabled(latest),
          f"{name} changed during recovery")
    print(docker(*args, "up", "-d", "--no-deps", "--no-build", "--pull", "never", "--force-recreate",
                 "--wait", "--wait-timeout", "120", service, timeout=150).strip())
    recovered = inspect(name)
    compose_service(recovered, project, service, volume, target)
    check(recovered["State"]["Running"] and recovered["Id"] != container_id, f"{name} did not recover")
    if service == "postgres":
        check(recovered["State"]["Health"]["Status"] == "healthy", "PostgreSQL failed its health check")
    print(f"Recovered {name} with its existing named volume")


def recover_dependencies(release):
    restore_dependency(release, "plow-load", "postgres", "plow_pg_data", "/var/lib/postgresql/data")
    restore_dependency(release, "plow-grafana", "loki", "loki-data", "/loki")
    restore_dependency(release, "plow-grafana", "tempo", "tempo-data", "/var/tempo")


def grafana_create_flag(container_id):
    container = inspect(GRAFANA)
    compose_service(container, "plow-grafana", "grafana", "grafana-data", "/var/lib/grafana")
    check(container["Id"] == container_id, "Managed Grafana changed before Compose create")
    if duplicate_start(container["State"]):
        check(restart_enabled(container), "Grafana's restart policy does not permit recovery")
        rootless_systemd()
        print("--force-recreate")


def owner_pid(pidfd):
    fields = dict(line.split(":", 1) for line in Path(f"/proc/self/fdinfo/{pidfd}").read_text().splitlines())
    return int(fields["Pid"])


def check_orphan(pid, runtime, container):
    check(pid > 1 and pid != container["State"]["Pid"], "Grafana socket peer belongs to the managed container")
    process = Path(f"/proc/{pid}")
    scope = next(line[3:] for line in (process / "cgroup").read_text().splitlines() if line.startswith("0::"))
    old = CONTAINER_SCOPE.fullmatch(scope)
    check(old and old[1] != container["Id"], "Grafana socket peer has no distinct old Docker scope")
    check(os.readlink(process / "exe") == "/usr/share/grafana/bin/grafana", "Unexpected socket peer executable")
    parent_line = next(line for line in (process / "status").read_text().splitlines() if line.startswith("PPid:"))
    parent = Path("/proc") / parent_line.split()[1]
    check(parent.stat().st_uid == UID and Path(os.readlink(parent / "exe")).name == "systemd"
          and b"--user" in (parent / "cmdline").read_bytes().split(b"\0"),
          "Grafana socket peer is not orphaned under the user manager")
    maps = (process / "uid_map").read_text().splitlines()
    check(maps[0].split() == ["0", str(UID), "1"], "Grafana socket peer has an unexpected user namespace")
    check((process / "root/run/plow").samefile(runtime / "access-grafana")
          and (process / "root/var/lib/grafana").samefile(mount(container, "/var/lib/grafana")["Source"]),
          "Grafana socket peer does not share the expected runtime and state mounts")
    rootless_systemd()
    ids = docker("container", "ls", "--all", "--no-trunc", "--quiet").splitlines()
    check(container["Id"] in ids and old[1] not in ids, "Docker still manages the socket peer or changed context")


def socket_inode(path):
    info = path.lstat()
    check(stat.S_ISSOCK(info.st_mode), "Grafana socket path is not a Unix socket")
    return info.st_dev, info.st_ino


def inactive(state):
    return state["Pid"] == 0 and state["Status"] in ("created", "exited", "restarting")


def recover_grafana_socket(runtime):
    directory = runtime / "access-grafana"
    path = directory / "grafana.sock"
    check(directory.is_dir() and not directory.is_symlink(), "Unexpected Grafana socket directory")
    try:
        previous = socket_inode(path)
    except FileNotFoundError:
        return

    container = inspect(GRAFANA)
    compose_service(container, "plow-grafana", "grafana", "grafana-data", "/var/lib/grafana")
    check(Path(mount(container, "/run/plow")["Source"]).samefile(directory), "Unexpected Grafana socket bind mount")

    with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as connection:
        connection.settimeout(2)
        try:
            connection.connect(str(path))
        except ConnectionRefusedError:
            check(inactive(container["State"]),
                  "Refusing to clear a socket while managed Grafana is starting or running")
        else:
            peer = struct.unpack("3i", connection.getsockopt(socket.SOL_SOCKET, socket.SO_PEERCRED, 12))[0]
            current = inspect(GRAFANA)
            if current["State"]["Pid"] == peer and peer > 1:
                return
            pidfd = connection.getsockopt(socket.SOL_SOCKET, SO_PEERPIDFD)
            try:
                pid = owner_pid(pidfd)
                check(pid == peer, "Grafana socket peer changed during inspection")
                check(current["Id"] == container["Id"], "Managed Grafana changed during recovery")
                check_orphan(pid, runtime, current)
                check(socket_inode(path) == previous, "Grafana socket changed during recovery")
                signal.pidfd_send_signal(pidfd, signal.SIGTERM)
                exited = select.poll()
                exited.register(pidfd, select.POLLIN)
                check(exited.poll(10_000), "Orphaned Grafana did not exit after SIGTERM")
                print("Stopped the orphaned Grafana process from a retired Docker scope")
            finally:
                os.close(pidfd)

    try:
        current_inode = socket_inode(path)
    except FileNotFoundError:
        return
    if current_inode != previous:
        return
    with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as probe:
        probe.settimeout(2)
        try:
            probe.connect(str(path))
        except ConnectionRefusedError:
            current = inspect(GRAFANA)
            check(current["Id"] == container["Id"] and inactive(current["State"]), "Managed Grafana changed during recovery")
            check(socket_inode(path) == previous, "Grafana socket changed during recovery")
            path.unlink()
            print("Removed Grafana socket with no listener")


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("mode", choices=("dependencies", "grafana-create", "socket"))
    parser.add_argument("path", type=Path)
    args = parser.parse_args()
    try:
        if args.mode == "socket":
            info = args.path.lstat()
            check(stat.S_ISDIR(info.st_mode) and info.st_uid == UID and stat.S_IMODE(info.st_mode) == 0o700,
                  "Grafana runtime directory must be private and owned by the current user")
            recover_grafana_socket(args.path)
        elif args.mode == "dependencies":
            recover_dependencies(args.path)
        else:
            grafana_create_flag(str(args.path))
    except (ValueError, KeyError, OSError, StopIteration, subprocess.SubprocessError) as error:
        sys.exit(f"Dashboard recovery stopped: {error}")
