#!/usr/bin/env python3
"""Run real Godot host/client processes and compare authoritative final states."""
from __future__ import annotations

import argparse
import json
import os
from pathlib import Path
import socket
import subprocess
import tempfile
import time

ROOT = Path(__file__).resolve().parents[1]


def free_port() -> int:
    with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as sock:
        sock.bind(("127.0.0.1", 0))
        return sock.getsockname()[1]


def run_match(godot: str, players: int, scenario: str, timeout: float) -> None:
    port = free_port()
    with tempfile.TemporaryDirectory(prefix="crater-network-") as work:
        directory = Path(work)
        processes: list[tuple[subprocess.Popen, object, Path, Path]] = []
        try:
            process_count = players + 1 if scenario in ("full", "running") else players
            for index in range(process_count):
                role = "host" if index == 0 else "client"
                result_path = directory / f"{index}.json"
                log_path = directory / f"{index}.log"
                log = log_path.open("w")
                command = [godot, "--headless", "--path", str(ROOT),
                           "--script", "res://tests/network_peer.gd", "--",
                           f"--role={role}", f"--players={players}", f"--port={port}",
                           f"--index={index}", f"--output={result_path}",
                           f"--scenario={scenario}"]
                process = subprocess.Popen(command, stdout=log, stderr=subprocess.STDOUT)
                processes.append((process, log, result_path, log_path))
                if index == 0:
                    time.sleep(0.5)
            deadline = time.monotonic() + timeout
            while any(process.poll() is None for process, _, _, _ in processes):
                if time.monotonic() > deadline:
                    raise AssertionError(f"{players}-player {scenario} timed out")
                if any(process.poll() not in (None, 0) for process, _, _, _ in processes):
                    raise AssertionError(f"A {players}-player {scenario} peer failed")
                time.sleep(0.1)
            results = []
            for process, log, result_path, log_path in processes:
                log.flush()
                assert process.returncode == 0, "Peer exited unsuccessfully"
                assert "ERROR:" not in log_path.read_text(), "Godot reported an error during the scenario"
                assert result_path.exists(), "Peer produced no result"
                result = json.loads(result_path.read_text())
                assert result.get("ok"), result
                results.append(result)
            host = results[0]
            if scenario == "settling":
                assert host.get("flat_driving_verified") and results[1].get("airborne_lock_verified"), results
                assert all(result.get("physics_snapshots_verified") == 1 for result in results), results
                for field in ("tank_poses_hash", "playback_digests"):
                    assert results[1][field] == host[field], f"Peers disagree on {field} after landing"
                print("PASS: movement physics / rate-limited grounded driving, airborne action lock, landing unlock and shared playback")
                return
            if scenario in ("full", "running"):
                field = "full_preserved" if scenario == "full" else "running_preserved"
                assert all(result.get(field) for result in results[:-1]), results
                assert results[-1].get("extra_rejected"), results
                print(f"PASS: {scenario} lobby / extra peer rejected without disturbing existing players")
                return
            if scenario == "leave":
                assert host.get("forfeit") and results[1].get("left"), results
                print("PASS: client leave / remaining player wins by forfeit")
                return
            if scenario == "host_exit":
                assert host.get("left") and results[1].get("host_exit_notified"), results
                print("PASS: host exit / client receives explicit session-ended reason")
                return
            if scenario == "protocol":
                assert all(result.get("protocol_rejected") for result in results), results
                print("PASS: incompatible protocol / explicit rejection without lobby admission")
                return
            if scenario == "expiry":
                assert host.get("forfeit") and host.get("grace_verified") and results[1].get("dropped"), results
                print("PASS: disconnect expiry / 30-second grace policy, pause, retirement and forfeit")
                return
            if scenario == "results_disconnect":
                assert host.get("results_frozen") and results[1].get("left"), results
                print("PASS: results departure / completed scores and winners remain immutable")
                return
            assert len({result["player_id"] for result in results}) == players
            for result in results[1:]:
                for field in ("scores", "turn_id", "terrain_hash", "tank_poses_hash", "winner_ids"):
                    assert result[field] == host[field], f"Peers disagree on {field}"
            if scenario in ("match", "rematch"):
                expected_shots = players * 10 * (2 if scenario == "rematch" else 1)
                for result in results:
                    assert result["physics_snapshots_verified"] == expected_shots, result
                    assert result["movement_timelines_verified"] > 0, result
                    assert result["playback_digests"] == host["playback_digests"], "Peers disagree on shot physics playback"
            if scenario in ("reconnect", "takeover"):
                assert results[1]["reconnected"], "Reconnect scenario did not disconnect"
            if scenario == "rematch":
                assert all(result["rematch_completed"] for result in results)
            print(f"PASS: {players} players / {scenario}; matching terrain, tank poses, scores, turns and physics playback")
        except Exception:
            for process, log, _, log_path in processes:
                if process.poll() is None:
                    process.terminate()
                log.flush()
                print(f"--- {log_path.name} ---")
                print(log_path.read_text()[-14000:])
            raise
        finally:
            for process, log, _, _ in processes:
                if process.poll() is None:
                    process.terminate()
                try:
                    process.wait(timeout=3)
                except subprocess.TimeoutExpired:
                    process.kill()
                    process.wait()
                log.close()


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--godot", default=os.environ.get("GODOT", str(ROOT / ".tools/godot")))
    parser.add_argument("--players", type=int, nargs="+", default=[2, 3, 4], choices=[2, 3, 4])
    parser.add_argument("--timeout", type=float, default=75)
    parser.add_argument("--scenarios", nargs="+", default=["match", "reconnect", "takeover", "rematch", "leave", "host_exit", "protocol", "expiry", "results_disconnect", "full", "running", "settling"],
                        choices=["match", "reconnect", "takeover", "rematch", "leave", "host_exit", "protocol", "expiry", "results_disconnect", "full", "running", "settling"])
    args = parser.parse_args()
    for players in args.players:
        for scenario in args.scenarios:
            if scenario == "full":
                if players == 4:
                    run_match(args.godot, players, scenario, args.timeout)
                continue
            if scenario != "match" and players != 2:
                continue
            run_match(args.godot, players, scenario, args.timeout)


if __name__ == "__main__":
    main()
