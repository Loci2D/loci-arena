#!/usr/bin/env python3
"""Pure-Python UDP client speaking the exact loci2d protobuf wire protocol."""

import math
import socket
import time
from dataclasses import dataclass, field
from typing import Dict, List, Optional, Tuple

import game_packets_pb2

FIXED_SCALE = 65536.0
SCHEMA_VERSION = 1


def float_to_bits(val: float) -> int:
    return int(math.floor(float(val) * FIXED_SCALE))


def bits_to_float(bits: int) -> float:
    return float(bits) / FIXED_SCALE


@dataclass
class EntitySnapshot:
    id: int
    name: str
    x: float
    y: float
    vx: float
    vy: float
    entity_type: int
    props: Dict[str, str] = field(default_factory=dict)

    def prop_float(self, key: str, default: float = 0.0) -> float:
        raw = self.props.get(key)
        if raw is None:
            return default
        try:
            return float(raw)
        except ValueError:
            return default

    def prop_bool(self, key: str, default: bool = False) -> bool:
        raw = self.props.get(key)
        if raw is None:
            return default
        return raw.lower() in ("true", "1", "yes")


class LociProtoClient:
    """Non-blocking UDP client for loci2d with session_token resume and trace capture."""

    def __init__(self, host: str, port: int, player_name: str):
        self.host = host
        self.port = int(port)
        self.player_name = player_name
        self.sock: Optional[socket.socket] = None
        self.seq = 0
        self.session_token: str = ""
        self.my_entity_id: Optional[int] = None
        self.initial_entity_id: Optional[int] = None
        self.entity_id_history: List[int] = []
        self.connected = False
        self.last_tick = 0
        self.last_packet_at = 0.0
        self.last_join_at = 0.0
        self.last_ping_at = 0.0
        self.entities: Dict[int, EntitySnapshot] = {}
        self.obstacles: Dict[int, dict] = {}
        self.globals: Dict[str, str] = {}
        self.match_state: int = 0
        self.match_winner: str = ""
        self.rejected_reasons: List[Tuple[int, str]] = []
        self.actions_seen: List[Tuple[int, int, int, float, float]] = []
        self.entity_history: Dict[int, List[Tuple[int, str, bool, float, float]]] = {}
        self.tick_timestamps: List[float] = []
        self.packets_received = 0
        self.packets_sent = 0
        self.blackout_active = False
        self.reopen_socket()

    def reopen_socket(self) -> None:
        if self.sock is not None:
            try:
                self.sock.close()
            except OSError:
                pass
        self.sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        self.sock.setblocking(False)
        self.sock.connect((self.host, self.port))

    def close(self) -> None:
        if self.sock is not None:
            try:
                self.sock.close()
            except OSError:
                pass
            self.sock = None

    def _send_packet(self, pkt: game_packets_pb2.GamePacket) -> None:
        if self.sock is None or self.blackout_active:
            return
        self.seq += 1
        pkt.sequence_id = self.seq
        pkt.timestamp = int(time.monotonic() * 1000)
        try:
            self.sock.send(pkt.SerializeToString())
            self.packets_sent += 1
        except OSError:
            pass

    def send_join(self, use_token: bool = True) -> None:
        pkt = game_packets_pb2.GamePacket()
        pkt.intent.join.player_name = self.player_name
        pkt.intent.join.schema_version = SCHEMA_VERSION
        if use_token and self.session_token:
            pkt.intent.join.session_token = self.session_token
        self.last_join_at = time.monotonic()
        self._send_packet(pkt)

    def send_ping(self) -> None:
        pkt = game_packets_pb2.GamePacket()
        pkt.intent.ping.SetInParent()
        self.last_ping_at = time.monotonic()
        self._send_packet(pkt)

    def send_move(self, dx: float, dy: float) -> None:
        pkt = game_packets_pb2.GamePacket()
        pkt.intent.move.direction.x_bits = float_to_bits(dx)
        pkt.intent.move.direction.y_bits = float_to_bits(dy)
        self._send_packet(pkt)

    def send_action(self, ability_id: int, aim_x: float, aim_y: float) -> None:
        pkt = game_packets_pb2.GamePacket()
        pkt.intent.action.ability_id = int(ability_id)
        pkt.intent.action.target_direction.x_bits = float_to_bits(aim_x)
        pkt.intent.action.target_direction.y_bits = float_to_bits(aim_y)
        self._send_packet(pkt)

    def send_disconnect(self, reason: str = "client_quit") -> None:
        pkt = game_packets_pb2.GamePacket()
        pkt.intent.disconnect.reason = reason
        self._send_packet(pkt)

    def poll(self, now: Optional[float] = None) -> int:
        if self.sock is None:
            return 0
        if now is None:
            now = time.monotonic()
        count = 0
        while True:
            try:
                data = self.sock.recv(65536)
            except BlockingIOError:
                break
            except OSError:
                break
            if not data:
                break
            recv_now = time.monotonic()
            count += 1
            self.packets_received += 1
            self.last_packet_at = recv_now
            sp = game_packets_pb2.ServerPacket()
            try:
                sp.ParseFromString(data)
            except Exception:
                continue

            which = sp.WhichOneof("payload")
            if which == "response":
                resp = sp.response
                if resp.session_token:
                    self.session_token = resp.session_token
                if resp.status.startswith("REJECTED") or resp.status.startswith("ERROR"):
                    self.rejected_reasons.append((self.last_tick, resp.status))
                # Some server responses carry assigned entity_id or ok status
                if "entity_id=" in resp.status:
                    try:
                        eid = int(resp.status.split("entity_id=")[1].split()[0].strip(",;"))
                        self._record_my_id(eid)
                    except ValueError:
                        pass
            elif which == "world_state":
                ws = sp.world_state
                is_new_tick = ws.tick > self.last_tick
                if is_new_tick:
                    self.last_tick = ws.tick
                    self.tick_timestamps.append(recv_now)
                self.match_state = ws.match_state
                self.match_winner = ws.match_winner
                self.globals = {g.key: g.value for g in ws.globals}
                new_ents: Dict[int, EntitySnapshot] = {}
                for ent in ws.entities:
                    props = {p.key: p.value for p in ent.properties}
                    snap = EntitySnapshot(
                        id=ent.id,
                        name=ent.name,
                        x=bits_to_float(ent.position.x_bits),
                        y=bits_to_float(ent.position.y_bits),
                        vx=bits_to_float(ent.velocity.x_bits),
                        vy=bits_to_float(ent.velocity.y_bits),
                        entity_type=ent.entity_type,
                        props=props,
                    )
                    new_ents[ent.id] = snap
                    if is_new_tick and ent.entity_type == game_packets_pb2.PLAYER:
                        self.entity_history.setdefault(ent.id, []).append((
                            ws.tick,
                            props.get("character_name", "").lower(),
                            snap.prop_bool("is_dead", False),
                            snap.prop_float("stunned_until", 0.0),
                            snap.prop_float("paralyzed_until", 0.0),
                        ))
                    if ent.name == self.player_name and ent.entity_type == game_packets_pb2.PLAYER:
                        self._record_my_id(ent.id)
                self.entities = new_ents
                if ws.obstacles:
                    self.obstacles = {
                        obs.id: {
                            "id": obs.id,
                            "blueprint": obs.blueprint,
                            "shape": obs.shape,
                            "x": bits_to_float(obs.position.x_bits),
                            "y": bits_to_float(obs.position.y_bits),
                            "w": bits_to_float(obs.width_bits),
                            "h": bits_to_float(obs.height_bits),
                            "r": bits_to_float(obs.radius_bits),
                            "is_solid": obs.is_solid,
                        }
                        for obs in ws.obstacles
                    }
                for act in ws.actions:
                    self.actions_seen.append((
                        ws.tick,
                        act.entity_id,
                        act.ability_id,
                        bits_to_float(act.target_direction.x_bits),
                        bits_to_float(act.target_direction.y_bits),
                    ))

        if not self.blackout_active:
            if not self.connected and (now - self.last_join_at) >= 0.8:
                self.send_join(use_token=True)
            elif self.connected and (now - self.last_ping_at) >= 0.4:
                self.send_ping()
        return count

    def _record_my_id(self, eid: int) -> None:
        self.my_entity_id = eid
        self.connected = True
        if self.initial_entity_id is None:
            self.initial_entity_id = eid
        if not self.entity_id_history or self.entity_id_history[-1] != eid:
            self.entity_id_history.append(eid)

    def my_entity(self) -> Optional[EntitySnapshot]:
        if self.my_entity_id is None:
            return None
        return self.entities.get(self.my_entity_id)
