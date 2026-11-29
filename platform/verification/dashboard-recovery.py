import importlib.util
import json
import os
from pathlib import Path
import socket
import subprocess
import sys
import tempfile


HELPER = Path(__file__).resolve().parents[1] / "enablement/deploy/recover-dashboard.py"
ERROR = "OCI runtime create failed: runc create failed: container with given ID already exists"


def container(project, service, volume, target, status="running", error="", pid=0):
    return {
        "Id": {"postgres": "a", "loki": "b", "tempo": "c", "grafana": "d"}[service] * 64,
        "Config": {
            "Image": f"{service}:fixture",
            "Labels": {
                f"com.docker.compose.{key}": value
                for key, value in {
                    "project": project, "service": service, "oneoff": "False", "container-number": "1",
                    "project.config_files": str(Path.home() / ".local/share/plow/load/releases"
                                                / ("a" * 40) / "load/enablement/deploy/compose.yaml"),
                }.items()
            },
        },
        "State": {"Pid": pid, "Running": status == "running", "Status": status,
                  "Error": error, "Health": {"Status": "healthy" if status == "running" else "unhealthy"}},
        "HostConfig": {"RestartPolicy": {"Name": "unless-stopped"}},
        "Mounts": [{"Type": "volume", "Name": f"{project}_{volume}", "Destination": target}],
    }


def fixture_docker(state_path):
    args = sys.argv[3:]
    state = json.loads(state_path.read_text())
    if args[:2] == ["container", "inspect"]:
        print(json.dumps([state[args[2]]]))
    elif args[:2] == ["container", "ls"]:
        print("\n".join(item["Id"] for item in state.values()))
    elif args[0] == "info":
        print(json.dumps({"CgroupDriver": "systemd", "SecurityOptions": ["name=rootless"]}))
    elif args[:2] == ["context", "inspect"]:
        print(f"unix:///run/user/{os.getuid()}/docker.sock")
    elif args[:2] == ["volume", "inspect"]:
        print(args[-1])
    elif args[0] == "compose":
        config = {"services": {}, "volumes": {}}
        for name, item in state.items():
            service = item["Config"]["Labels"]["com.docker.compose.service"]
            project = item["Config"]["Labels"]["com.docker.compose.project"]
            if args[2] != project:
                continue
            volume = item["Mounts"][0]["Name"].removeprefix(project + "_")
            config["volumes"][volume] = {"name": item["Mounts"][0]["Name"]}
            config["services"][service] = {"image": item["Config"]["Image"], "restart": "unless-stopped", "volumes": [{
                "type": "volume", "source": volume, "target": item["Mounts"][0]["Destination"],
            }]}
        if "config" in args:
            print(json.dumps(config))
        else:
            expected = ["up", "-d", "--no-deps", "--no-build", "--pull", "never", "--force-recreate",
                        "--wait", "--wait-timeout", "120"]
            assert args[args.index("up"):-1] == expected
            item = state[f"{args[2]}-{args[-1]}-1"]
            assert item["State"]["Error"] == ERROR
            item["Id"] = "e" + item["Id"][1:]
            item["State"].update({"Running": True, "Status": "running", "Error": "", "Health": {"Status": "healthy"}})
            state_path.write_text(json.dumps(state))
    else:
        raise AssertionError("Unexpected Docker arguments")


def keep_listener(path):
    with socket.socket(socket.AF_UNIX) as server:
        server.bind(str(path))
        server.listen()
        print("ready", flush=True)
        while True:
            sock, _ = server.accept()
            sock.close()


def orphan_process_fixture(job, runtime, storage, pid, container_id):
    proc = job / "proc"
    process = proc / str(pid)
    parent = proc / "42"
    parent.mkdir(parents=True)
    (parent / "exe").symlink_to("/usr/lib/systemd/systemd")
    (parent / "cmdline").write_bytes(b"/usr/lib/systemd/systemd\0--user\0")
    for target in ("root/run", "root/var/lib"):
        (process / target).mkdir(parents=True)
    uid = os.getuid()
    scope = f"/user.slice/user-{uid}.slice/user@{uid}.service/user.slice/docker-{container_id}.scope"
    (process / "cgroup").write_text(f"0::{scope}\n")
    (process / "exe").symlink_to("/usr/share/grafana/bin/grafana")
    (process / "status").write_text("PPid:\t42\n")
    (process / "uid_map").write_text(f"0 {uid} 1\n")
    (process / "root/run/plow").symlink_to(runtime / "access-grafana")
    (process / "root/var/lib/grafana").symlink_to(storage)
    return proc


def simulate_orphan(runtime, proc, pid):
    sys.dont_write_bytecode = True
    spec = importlib.util.spec_from_file_location("recover_dashboard", HELPER)
    helper = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(helper)

    def read_path(path):
        if path == "/proc":
            return proc
        if path == f"/proc/{pid}":
            return proc / pid
        return Path(path)

    helper.Path = read_path
    try:
        helper.recover_grafana_socket(runtime)
    except ValueError as error:
        sys.exit(str(error))


def setup_fixture(job):
    state_path = job / "docker.json"
    fake = job / "docker"
    fake.write_text(f'#!/bin/sh\nexec "{sys.executable}" "{__file__}" docker "{state_path}" "$@"\n')
    fake.chmod(0o700)
    runtime = job / "runtime"
    runtime.mkdir(mode=0o700)
    directory = runtime / "access-grafana"
    directory.mkdir()
    storage = job / "volume"
    storage.mkdir()
    state = {
        "plow-load-postgres-1": container("plow-load", "postgres", "plow_pg_data", "/var/lib/postgresql/data"),
        "plow-grafana-loki-1": container("plow-grafana", "loki", "loki-data", "/loki"),
        "plow-grafana-tempo-1": container("plow-grafana", "tempo", "tempo-data", "/var/tempo"),
        "plow-grafana-grafana-1": container("plow-grafana", "grafana", "grafana-data", "/var/lib/grafana", "exited"),
    }
    grafana = state["plow-grafana-grafana-1"]
    grafana["Mounts"][0]["Source"] = str(storage)
    grafana["Mounts"].append({"Type": "bind", "Source": str(directory), "Destination": "/run/plow"})
    environment = {**os.environ, "PATH": f"{job}:{os.environ['PATH']}"}
    return state_path, state, environment, runtime, directory / "grafana.sock", storage


def execute(environment, mode, path):
    result = subprocess.run([sys.executable, str(HELPER), mode, str(path)], env=environment,
                            text=True, capture_output=True, timeout=30)
    return result.returncode, result.stdout + result.stderr


def verify(job):
    state_path, state, env, runtime, path, storage = setup_fixture(job)
    state_path.write_text(json.dumps(state))
    assert execute(env, "dependencies", job) == (0, "")
    for key in ("plow-load-postgres-1", "plow-grafana-loki-1", "plow-grafana-tempo-1"):
        original = state[key]
        original["State"].update({"Running": False, "Status": "exited", "Error": ""})
        state_path.write_text(json.dumps(state))
        baseline = state_path.read_text()
        code, note = execute(env, "dependencies", job)
        assert code == 1 and "unavailable outside the duplicate-ID recovery case" in note, note
        assert state_path.read_text() == baseline

        original["State"]["Error"] = ERROR
        original["HostConfig"]["RestartPolicy"]["Name"] = "no"
        state_path.write_text(json.dumps(state))
        baseline = state_path.read_text()
        code, note = execute(env, "dependencies", job)
        assert code == 1 and "unavailable outside the duplicate-ID recovery case" in note, note
        assert state_path.read_text() == baseline
        original["HostConfig"]["RestartPolicy"]["Name"] = "unless-stopped"
        state_path.write_text(json.dumps(state))
        code, note = execute(env, "dependencies", job)
        assert code == 0 and f"Recovered {key} with its existing named volume" in note, note
        state = json.loads(state_path.read_text())
        assert state[key]["Mounts"] == original["Mounts"]
        assert state[key]["Id"] != original["Id"]
        assert execute(env, "dependencies", job) == (0, "")

    grafana = state["plow-grafana-grafana-1"]
    assert execute(env, "grafana-create", grafana["Id"]) == (0, "")
    grafana["State"]["Error"] = ERROR
    state_path.write_text(json.dumps(state))
    assert execute(env, "grafana-create", grafana["Id"]) == (0, "--force-recreate\n")
    grafana["State"]["Error"] = ""
    state_path.write_text(json.dumps(state))
    assert execute(env, "socket", runtime) == (0, "")
    with socket.socket(socket.AF_UNIX) as stale:
        stale.bind(str(path))
    code, note = execute(env, "socket", runtime)
    assert code == 0 and "Removed Grafana socket with no listener" in note and not path.exists(), note
    path.write_text("fixture")
    code, note = execute(env, "socket", runtime)
    assert code == 1 and "is not a Unix socket" in note and path.read_text() == "fixture", note
    path.unlink()

    with subprocess.Popen([sys.executable, __file__, "listen", str(path)], stdout=subprocess.PIPE) as listener:
        try:
            assert listener.stdout.readline() == b"ready\n"
            inode = path.stat().st_ino
            code, note = execute(env, "socket", runtime)
            assert code == 1 and "no distinct old Docker scope" in note and listener.poll() is None, note
            assert path.stat().st_ino == inode
            state["plow-grafana-grafana-1"]["State"].update({"Pid": listener.pid, "Status": "running"})
            state_path.write_text(json.dumps(state))
            assert execute(env, "socket", runtime) == (0, "")
            assert listener.poll() is None and path.stat().st_ino == inode

            grafana = state["plow-grafana-grafana-1"]
            grafana["State"].update({"Pid": 0, "Status": "exited", "Error": ERROR})
            old_id = grafana["Id"]
            proc = orphan_process_fixture(job, runtime, storage, listener.pid, old_id)
            command = [sys.executable, __file__, "orphan", str(runtime), str(proc), str(listener.pid)]
            state_path.write_text(json.dumps(state))
            result = subprocess.run(command, env=env, text=True, capture_output=True, timeout=15)
            assert result.returncode == 1 and "no distinct old Docker scope" in result.stderr
            assert listener.poll() is None and path.stat().st_ino == inode
            assert execute(env, "grafana-create", old_id) == (0, "--force-recreate\n")

            grafana["Id"] = "f" * 64
            grafana["State"].update({"Status": "created", "Error": ""})
            state["retired"] = {"Id": old_id}
            state_path.write_text(json.dumps(state))
            result = subprocess.run(command, env=env, text=True, capture_output=True, timeout=15)
            assert result.returncode == 1 and "Docker still manages the socket peer" in result.stderr
            assert listener.poll() is None and path.stat().st_ino == inode
            del state["retired"]
            state_path.write_text(json.dumps(state))
            result = subprocess.run(command, env=env, text=True, capture_output=True, timeout=15)
            assert result.returncode == 0, result.stdout + result.stderr
            assert listener.wait(timeout=5) == -15 and not path.exists()
        finally:
            if listener.poll() is None:
                listener.terminate()
                listener.wait(timeout=5)
    assert storage.is_dir()
    print("Verified dependency recovery, operator holds, state volume identity, and Unix socket recovery with kernel PID handles")


if __name__ == "__main__":
    if sys.argv[1:2] == ["docker"]:
        fixture_docker(Path(sys.argv[2]))
    elif sys.argv[1:2] == ["listen"]:
        keep_listener(Path(sys.argv[2]))
    elif sys.argv[1:2] == ["orphan"]:
        simulate_orphan(Path(sys.argv[2]), Path(sys.argv[3]), sys.argv[4])
    else:
        with tempfile.TemporaryDirectory(prefix="apparent-dev-plow-recovery-", dir="/tmp") as directory:
            verify(Path(directory))
