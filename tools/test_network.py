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
            for index in range(players):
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
            for process, log, result_path, _ in processes:
                log.flush()
                assert process.returncode == 0, "Peer exited unsuccessfully"
                assert result_path.exists(), "Peer produced no result"
                result = json.loads(result_path.read_text())
                assert result.get("ok"), result
                results.append(result)
            host = results[0]
            if scenario == "leave":
                assert host.get("forfeit") and results[1].get("left"), results
                print("PASS: client leave / remaining player wins by forfeit")
                return
            if scenario == "host_exit":
                assert host.get("left") and results[1].get("host_exit_notified"), results
                print("PASS: host exit / client receives explicit session-ended reason")
                return
            assert len({result["player_id"] for result in results}) == players
            for result in results[1:]:
                for field in ("scores", "turn_id", "terrain_hash", "winner_ids"):
                    assert result[field] == host[field], f"Peers disagree on {field}"
            if scenario == "reconnect":
                assert results[1]["reconnected"], "Reconnect scenario did not disconnect"
            if scenario == "rematch":
                assert all(result["rematch_completed"] for result in results)
            print(f"PASS: {players} players / {scenario}; matching terrain, scores, turns and winner")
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
    parser.add_argument("--scenarios", nargs="+", default=["match", "reconnect", "rematch", "leave", "host_exit"],
                        choices=["match", "reconnect", "rematch", "leave", "host_exit"])
    args = parser.parse_args()
    for players in args.players:
        for scenario in args.scenarios:
            if scenario != "match" and players != 2:
                continue
            run_match(args.godot, players, scenario, args.timeout)


if __name__ == "__main__":
    main()
