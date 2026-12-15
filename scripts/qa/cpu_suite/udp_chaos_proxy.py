#!/usr/bin/env python3
"""Seeded UDP Chaos Proxy for loci2d (delay, jitter, loss, burst drop, reorder, dup, blackout)."""

import heapq
import itertools
import random
import select
import socket
import threading
import time
from collections import Counter
from typing import Dict, Optional, Tuple


PROFILE_PARAMS = {
    "clean": {"delay_ms": 0.0, "jitter_ms": 0.0, "loss": 0.0, "reorder": 0.0, "dup": 0.0, "burst_prob": 0.0},
    "wifi": {"delay_ms": 35.0, "jitter_ms": 15.0, "loss": 0.04, "reorder": 0.01, "dup": 0.005, "burst_prob": 0.0},
    "rough": {"delay_ms": 90.0, "jitter_ms": 45.0, "loss": 0.12, "reorder": 0.05, "dup": 0.03, "burst_prob": 0.01},
    "burst_loss": {"delay_ms": 45.0, "jitter_ms": 20.0, "loss": 0.03, "reorder": 0.02, "dup": 0.02, "burst_prob": 0.04},
}


class UdpChaosProxy:
    """Single-client bidirectional UDP chaos proxy running in a background thread."""

    def __init__(self, target_host: str, target_port: int, profile: str = "clean", seed: int = 42):
        self.target_host = target_host
        self.target_port = int(target_port)
        self.profile = profile
        self.params = dict(PROFILE_PARAMS.get(profile, PROFILE_PARAMS["clean"]))
        self.rng = random.Random(seed)
        self.downstream = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        self.downstream.bind(("127.0.0.1", 0))
        self.listen_port = self.downstream.getsockname()[1]
        self.upstream = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        self.upstream.connect((self.target_host, self.target_port))
        self._stop = threading.Event()
        self._blackout_until = 0.0
        self._burst_until = 0.0
        self.stats: Counter = Counter()
        self._thread: Optional[threading.Thread] = None

    def start(self) -> int:
        self._thread = threading.Thread(target=self._loop, daemon=True)
        self._thread.start()
        return self.listen_port

    def trigger_blackout(self, duration_sec: float) -> None:
        self._blackout_until = time.monotonic() + max(0.0, duration_sec)
        self.stats["blackout_triggered"] += 1

    def stop(self) -> Dict[str, int]:
        self._stop.set()
        if self._thread is not None:
            self._thread.join(timeout=2.0)
        for s in (self.downstream, self.upstream):
            try:
                s.close()
            except OSError:
                pass
        return dict(self.stats)

    def _loop(self) -> None:
        pending = []
        counter = itertools.count()
        peer: Optional[Tuple[str, int]] = None
        p = self.params

        while not self._stop.is_set():
            now = time.monotonic()
            in_blackout = now < self._blackout_until
            if in_blackout and pending:
                self.stats["blackout_cleared_queue"] += len(pending)
                pending.clear()

            while pending and pending[0][0] <= now:
                _, _, outbound, data = heapq.heappop(pending)
                try:
                    if outbound:
                        self.upstream.send(data)
                    elif peer is not None:
                        self.downstream.sendto(data, peer)
                    self.stats["forwarded"] += 1
                except OSError:
                    pass

            try:
                ready, _, _ = select.select([self.downstream, self.upstream], [], [], 0.005)
            except (OSError, ValueError):
                break

            for src in ready:
                try:
                    data, sender = src.recvfrom(65535)
                except OSError:
                    continue
                outbound = src is self.downstream
                if outbound:
                    peer = sender

                if in_blackout:
                    self.stats["blackout_drop"] += 1
                    continue

                if now >= self._burst_until and p["burst_prob"] > 0 and self.rng.random() < p["burst_prob"]:
                    self._burst_until = now + self.rng.uniform(0.2, 0.55)
                    self.stats["burst_started"] += 1

                if now < self._burst_until:
                    self.stats["burst_drop"] += 1
                    continue

                if p["loss"] > 0 and self.rng.random() < p["loss"]:
                    self.stats["loss_drop"] += 1
                    continue

                lag = max(0.0, p["delay_ms"] + self.rng.uniform(-p["jitter_ms"], p["jitter_ms"])) / 1000.0
                if p["reorder"] > 0 and self.rng.random() < p["reorder"]:
                    lag += self.rng.uniform(0.04, 0.14)
                    self.stats["reordered"] += 1

                heapq.heappush(pending, (now + lag, next(counter), outbound, data))

                if p["dup"] > 0 and self.rng.random() < p["dup"]:
                    dup_lag = lag + self.rng.uniform(0.005, 0.04)
                    heapq.heappush(pending, (now + dup_lag, next(counter), outbound, data))
                    self.stats["duplicated"] += 1
