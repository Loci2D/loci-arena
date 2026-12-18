#!/usr/bin/env python3
"""Headless LÖVE2D SDK torture test (loci.lua + movement_sync.lua) over UdpChaosProxy."""

import csv
import json
import math
import os
import re
import subprocess
import time
from contextlib import ExitStack
from pathlib import Path
from typing import Dict, List, Optional

from arena_geometry import prepare_arena_stage
from udp_chaos_proxy import UdpChaosProxy

HEADLESS_CLIENT_LUA = r'''
local loci, sync, trace, role
local stop_after, release_phase, first_id, initial_x, initial_y
local outage_at, reconnect_at, released_at, observed_tick
local direction_x, direction_y, input = 1, 0, 0
local started_at

local function mark(filename)
    assert(io.open(filename, "w")):close()
end

local function exists(filename)
    local file = io.open(filename, "r")
    if not file then return false end
    file:close()
    return true
end

local function write_sample(event, entity, now)
    trace:write(string.format("%s,%.4f,%d,%d,%d,%.4f,%.4f,%.4f,%.4f\n",
        event, now - started_at, loci._last_state_tick or 0, input,
        entity and entity.id or 0, entity and entity.x or 0, entity and entity.y or 0,
        entity and entity.vx or 0, entity and entity.vy or 0))
end

local function load_client()
    role = assert(os.getenv("LOCI_TEST_ROLE"))
    local sdk = assert(os.getenv("LOCI_TEST_SDK"))
    local source = assert(os.getenv("LOCI_TEST_SOURCE"))
    local port = assert(tonumber(os.getenv("LOCI_TEST_PORT")))
    stop_after = assert(tonumber(os.getenv("LOCI_TEST_TIMEOUT")))
    release_phase = os.getenv("LOCI_TEST_PHASE") or "held"
    package.path = sdk .. "/?.lua;" .. sdk .. "/?/init.lua;" .. sdk .. "/lib/?.lua;"
        .. source .. "/?.lua;" .. package.path
    package.cpath = sdk .. "/lib/?.so;" .. package.cpath
    loci = require("loci")
    sync = require("movement_sync").new()
    started_at = love.timer.getTime()
    trace = assert(io.open(role .. ".csv", "w"))
    trace:setvbuf("line")
    trace:write("event,seconds,tick,input,id,x,y,vx,vy\n")
    if role == "observer" then loci.netcode.prediction_enabled = false end
    loci.on_connection_lost = function()
        sync:on_connection_lost()
        write_sample("lost", nil, love.timer.getTime())
    end
    loci.on_reconnected = function()
        reconnect_at = love.timer.getTime()
        sync:on_reconnected()
        write_sample("reconnected", loci.get_my_entity(), reconnect_at)
    end
    assert(loci.connect("127.0.0.1", port, "SdkTorture_" .. role, sdk .. "/lib/", 30),
        "SDK connection setup failed")
end

local function actor(now, entity)
    if entity and not first_id then
        first_id = entity.id
        initial_x, initial_y = entity.x, entity.y
        direction_x = initial_x > 0 and -1 or 1
        input = 1
        write_sample("joined", entity, now)
    end
    if entity and first_id and not outage_at
        and math.abs(entity.x - initial_x) + math.abs(entity.y - initial_y) > 0.5 then
        outage_at = now
        write_sample("outage", entity, now)
        mark("outage.request")
    end
    if not released_at and outage_at then
        local release_now = release_phase == "outage" and now - outage_at >= 0.25
        if reconnect_at then
            local hold = release_phase == "held" and 0.4 or 0.0
            release_now = release_now or now - reconnect_at >= hold
        end
        if release_now then
            input = 0
            released_at = now
            write_sample("released", entity, now)
        end
    end
    sync:step(entity, input * direction_x, input * direction_y, loci._last_state_tick or 0, now, loci)
    if entity and loci._last_state_tick ~= observed_tick then
        observed_tick = loci._last_state_tick
        write_sample("sample", entity, now)
    end
end

local function observer(now)
    if not first_id and loci.get_my_entity() then
        first_id = loci.get_my_entity().id
        mark("observer.ready")
    end
    if loci._last_state_tick == observed_tick then return end
    observed_tick = loci._last_state_tick
    for _, entity in ipairs(loci.get_entities_by_type("player")) do
        if entity.id ~= first_id then write_sample("sample", entity, now) end
    end
end

function love.run()
    load_client()
    local previous = started_at
    return function()
        local now = love.timer.getTime()
        if exists("stop.request") or now - started_at >= stop_after then
            trace:close()
            return 0
        end
        loci.update(now - previous)
        previous = now
        if role == "actor" then actor(now, loci.get_my_entity()) else observer(now) end
        love.timer.sleep(1 / 120)
    end
end
'''

HEADLESS_CONF_LUA = '''
function love.conf(t)
    t.window = false
    t.modules.window = false
    t.modules.graphics = false
    t.modules.audio = false
    t.modules.sound = false
end
'''


def _stop_proc(proc: subprocess.Popen, graceful: bool = False) -> None:
    try:
        if proc.poll() is None and graceful:
            proc.communicate(input=b"stop\n", timeout=8)
        elif proc.poll() is None:
            proc.terminate()
            proc.wait(timeout=3)
    except (subprocess.TimeoutExpired, BrokenPipeError, OSError):
        proc.kill()
        proc.wait()


def _read_rows(path: Path) -> List[dict]:
    with path.open(newline="", errors="replace") as f:
        return list(csv.DictReader(f))


def run_sdk_torture(repo_dir: Path, love_bin: Path, work_dir: Path,
                    seed: int, profile: str = "wifi",
                    outage_ms: int = 5200, phase: str = "held",
                    arena: str = "mata_mata_grande",
                    stage_root: Optional[Path] = None) -> dict:
    work_dir.mkdir(parents=True, exist_ok=True)
    client_dir = work_dir / "client_app"
    client_dir.mkdir(exist_ok=True)
    (client_dir / "main.lua").write_text(HEADLESS_CLIENT_LUA)
    (client_dir / "conf.lua").write_text(HEADLESS_CONF_LUA)

    binary = repo_dir / "bin/loci2d"
    sdk_dir = repo_dir / "client/loci2d"
    if stage_root is None:
        stage_root = work_dir / "_stage"
        prepare_arena_stage(repo_dir, stage_root, arena)
    server_log = work_dir / "server.log"
    server_csv = work_dir / "server.csv"
    replay_file = work_dir / "match.loci"

    env = dict(
        os.environ,
        BIND_ADDR="127.0.0.1:0",
        TICK_RATE="30",
        CLIENT_TIMEOUT_SECS="100",
        SESSION_GRACE_PERIOD_SECS="30",
        SDL_VIDEODRIVER="dummy",
        SDL_AUDIODRIVER="dummy",
        LOCI_TEST_SDK=str(sdk_dir),
        LOCI_TEST_SOURCE=str(repo_dir / "client/src"),
        LOCI_TEST_PHASE=phase,
    )
    limit = outage_ms / 1000.0 + 7.0
    failures: List[str] = []
    infra_error = None
    replay_ok = False

    try:
        with ExitStack() as stack:
            log_fh = stack.enter_context(server_log.open("wb"))
            server = subprocess.Popen(
                [
                    str(binary), "--scripts-dir", str(stage_root), "--map", arena,
                    "--seed", str(seed), "--record", str(replay_file),
                    "--record-csv", str(server_csv), "--log-level", "info",
                ],
                cwd=work_dir, env=env, stdin=subprocess.PIPE, stdout=log_fh, stderr=subprocess.STDOUT,
            )
            stack.callback(_stop_proc, server, True)

            deadline = time.monotonic() + 8.0
            port = None
            while time.monotonic() < deadline:
                txt = server_log.read_text(errors="replace") if server_log.is_file() else ""
                m = re.search(r"Bound to 127\.0\.0\.1:(\d+)", txt)
                if m and "Server running" in txt:
                    port = int(m[1])
                    break
                time.sleep(0.02)
            if port is None:
                raise RuntimeError("loci2d failed to bind")

            proxy = UdpChaosProxy("127.0.0.1", port, profile=profile, seed=seed)
            proxy_port = proxy.start()
            stack.callback(proxy.stop)

            def start_love(role: str, peer_port: int) -> subprocess.Popen:
                cenv = dict(env, LOCI_TEST_ROLE=role, LOCI_TEST_PORT=str(peer_port),
                            LOCI_TEST_TIMEOUT=str(limit + (6.0 if role == "observer" else 0.0)))
                clog = stack.enter_context((work_dir / f"{role}.log").open("wb"))
                p = subprocess.Popen(
                    [str(love_bin), str(client_dir)],
                    cwd=work_dir, env=cenv, stdin=subprocess.DEVNULL, stdout=clog, stderr=subprocess.STDOUT,
                )
                stack.callback(_stop_proc, p, False)
                return p

            observer = start_love("observer", port)
            obs_deadline = time.monotonic() + 8.0
            while time.monotonic() < obs_deadline and not (work_dir / "observer.ready").exists():
                if observer.poll() is not None:
                    raise RuntimeError(f"observer exited early ({observer.returncode})")
                time.sleep(0.02)

            actor = start_love("actor", proxy_port)
            blackout_triggered = False
            run_deadline = time.monotonic() + limit + 4.0
            while actor.poll() is None and time.monotonic() < run_deadline:
                if not blackout_triggered and (work_dir / "outage.request").exists():
                    blackout_triggered = True
                    proxy.trigger_blackout(outage_ms / 1000.0)
                time.sleep(0.02)

            (work_dir / "stop.request").touch()
            observer.wait(timeout=5.0)
            if actor.returncode not in (0, None):
                failures.append(f"actor_exit_{actor.returncode}")

        if replay_file.is_file():
            replay_ok = subprocess.run(
                [str(binary), "--replay", str(replay_file), "--verify", "--log-level", "warn"],
                cwd=work_dir, env=env, capture_output=True, timeout=25, check=False,
            ).returncode == 0
        if not replay_ok:
            failures.append("replay_diverged")

        actor_rows = _read_rows(work_dir / "actor.csv")
        obs_rows = _read_rows(work_dir / "observer.csv")
        srv_rows = _read_rows(server_csv)
        events = {r["event"]: r for r in actor_rows if r["event"] != "sample"}
        if "joined" not in events or "released" not in events:
            failures.append("sdk_lifecycle_incomplete")
        else:
            eid = events["joined"]["id"]
            if "reconnected" not in events:
                failures.append("sdk_reconnect_missing")
            elif events["reconnected"]["id"] != eid:
                failures.append("sdk_entity_changed_on_reconnect")
            anchor = max(int(events["released"]["tick"]), int(events.get("reconnected", {}).get("tick", 0)))
            landed = [r for r in srv_rows if r["entity_id"] == eid and int(r["tick"]) >= anchor + 45]
            auth = {r["tick"]: r for r in landed}
            if len(landed) < 5:
                failures.append("sdk_insufficient_settled_rows")
            elif any(math.hypot(float(r.get("vel_x") or r.get("vx") or 0.0), float(r.get("vel_y") or r.get("vy") or 0.0)) > 0.01 for r in landed):
                failures.append("sdk_server_kept_moving")
            else:
                for label, samples in (("actor", actor_rows), ("observer", obs_rows)):
                    aligned = [r for r in samples if r["event"] == "sample" and r["id"] == eid and r["tick"] in auth]
                    if len(aligned) < 3:
                        failures.append(f"sdk_insufficient_samples_{label}")
                    else:
                        a = aligned[-1]
                        s = auth[a["tick"]]
                        if math.hypot(float(a["x"]) - float(s["pos_x"]), float(a["y"]) - float(s["pos_y"])) > 3.0:
                            failures.append(f"sdk_position_diverged_{label}")
    except Exception as exc:
        infra_error = str(exc)

    return {
        "seed": seed,
        "arena": arena,
        "profile": profile,
        "outage_ms": outage_ms,
        "phase": phase,
        "infra_error": infra_error,
        "replay_verified": replay_ok,
        "failures": sorted(set(failures)),
    }
