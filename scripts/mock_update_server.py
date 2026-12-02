#!/usr/bin/env python3
"""
Servidor HTTP local de simulacao do Auto-Updater para Loci Arena (PC e Mobile via LAN).

Exemplos de uso:
  # 1. Fluxo padrao: empacota v0.9.9 automaticamente e serve version.json + game.love na porta 8081
  python3 scripts/mock_update_server.py --version 0.9.9 --throttle-kbps 500

  # 2. Simular hash SHA-256 invalido (teste de seguranca / rejeicao de pacote corrompido)
  python3 scripts/mock_update_server.py --version 0.9.9 --corrupt-hash

  # 3. Simular queda de rede na consulta inicial (teste de fallback offline)
  python3 scripts/mock_update_server.py --fail-check

  # 4. Simular corte de conexao no meio do download (teste de recuperacao/retry)
  python3 scripts/mock_update_server.py --version 0.9.9 --fail-download
"""

import argparse
import hashlib
import json
import os
import shutil
import socket
import subprocess
import tempfile
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path


def detect_lan_ip() -> str:
    try:
        with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as s:
            s.connect(("8.8.8.8", 80))
            return s.getsockname()[0]
    except Exception:
        return "127.0.0.1"


def build_test_package(repo_root: Path, out_dir: Path, version: str, notes: str) -> dict:
    pkg_script = repo_root / "scripts" / "package_love.sh"
    love_path = out_dir / "game.love"
    manifest_path = out_dir / "version.json"

    env = os.environ.copy()
    env["APP_VERSION"] = version
    env["RELEASE_NOTES"] = notes
    env["MANIFEST_PATH"] = str(manifest_path)

    subprocess.run(["bash", str(pkg_script), str(love_path), version], cwd=str(repo_root), env=env, check=True)

    love_bytes = love_path.read_bytes()
    sha256_hex = hashlib.sha256(love_bytes).hexdigest()
    (out_dir / "SHA256SUMS.txt").write_text(f"{sha256_hex}  game.love\n", encoding="utf-8")

    return {
        "love_path": love_path,
        "manifest_path": manifest_path,
        "sha256": sha256_hex,
        "size": len(love_bytes),
        "version": version,
        "notes": notes,
    }


def make_handler(ctx: dict):
    class UpdateHandler(BaseHTTPRequestHandler):
        protocol_version = "HTTP/1.1"

        def log_message(self, fmt, *args):
            print(f"[MockUpdateServer] {self.address_string()} - {fmt % args}")

        def _base_url(self) -> str:
            host = self.headers.get("Host") or f"127.0.0.1:{ctx['port']}"
            return f"http://{host}"

        def _send_json(self, code: int, payload: dict):
            raw = json.dumps(payload, indent=2).encode("utf-8")
            self.send_response(code)
            self.send_header("Content-Type", "application/json; charset=utf-8")
            self.send_header("Content-Length", str(len(raw)))
            self.send_header("Connection", "close")
            self.end_headers()
            self.wfile.write(raw)

        def do_GET(self):
            path = self.path.split("?", 1)[0]

            if path in ("/", "/version.json"):
                if ctx["fail_check"]:
                    self._send_json(503, {"error": "Simulated service unavailable"})
                    return

                sha = "0" * 64 if ctx["corrupt_hash"] else ctx["sha256"]
                manifest = {
                    "version": ctx["version"],
                    "url": f"{self._base_url()}/game.love",
                    "sha256": sha,
                    "size": ctx["size"],
                    "min_native_abi": ctx["min_native_abi"],
                    "notes": ctx["notes"],
                }
                if ctx.get("apk_url"):
                    manifest["apk_url"] = ctx["apk_url"]
                self._send_json(200, manifest)
                return

            if path == "/api/releases/latest":
                if ctx["fail_check"]:
                    self._send_json(503, {"message": "API unavailable"})
                    return
                sha = "0" * 64 if ctx["corrupt_hash"] else ctx["sha256"]
                gh_payload = {
                    "tag_name": f"v{ctx['version']}",
                    "name": f"Loci Arena v{ctx['version']}",
                    "body": ctx["notes"],
                    "assets": [
                        {
                            "name": "game.love",
                            "size": ctx["size"],
                            "digest": f"sha256:{sha}",
                            "browser_download_url": f"{self._base_url()}/game.love",
                        },
                        {
                            "name": "SHA256SUMS.txt",
                            "size": len((ctx['out_dir'] / 'SHA256SUMS.txt').read_bytes()),
                            "browser_download_url": f"{self._base_url()}/SHA256SUMS.txt",
                        },
                    ],
                }
                self._send_json(200, gh_payload)
                return

            if path == "/SHA256SUMS.txt":
                raw = (ctx["out_dir"] / "SHA256SUMS.txt").read_bytes()
                self.send_response(200)
                self.send_header("Content-Type", "text/plain; charset=utf-8")
                self.send_header("Content-Length", str(len(raw)))
                self.send_header("Connection", "close")
                self.end_headers()
                self.wfile.write(raw)
                return

            if path == "/game.love":
                if ctx["fail_download"]:
                    self.send_response(500)
                    self.send_header("Content-Length", "0")
                    self.send_header("Connection", "close")
                    self.end_headers()
                    return

                data = ctx["love_path"].read_bytes()
                total = len(data)
                start, end = 0, total - 1
                status = 200

                range_hdr = self.headers.get("Range")
                if range_hdr and range_hdr.startswith("bytes="):
                    parts = range_hdr[6:].split("-", 1)
                    if parts[0].isdigit():
                        start = int(parts[0])
                    if len(parts) > 1 and parts[1].isdigit():
                        end = min(total - 1, int(parts[1]))
                    if 0 <= start <= end < total:
                        status = 206

                slice_bytes = data[start : end + 1]
                self.send_response(status)
                self.send_header("Content-Type", "application/octet-stream")
                self.send_header("Accept-Ranges", "bytes")
                if status == 206:
                    self.send_header("Content-Range", f"bytes {start}-{end}/{total}")
                self.send_header("Content-Length", str(len(slice_bytes)))
                self.send_header("Connection", "close")
                self.end_headers()

                chunk_size = 16384
                kbps = ctx["throttle_kbps"]
                for off in range(0, len(slice_bytes), chunk_size):
                    piece = slice_bytes[off : off + chunk_size]
                    try:
                        self.wfile.write(piece)
                        self.wfile.flush()
                    except BrokenPipeError:
                        break
                    if kbps and kbps > 0:
                        time.sleep(len(piece) / (kbps * 1024.0))
                return

            self._send_json(404, {"error": "Not found"})

    return UpdateHandler


def main():
    parser = argparse.ArgumentParser(description="Servidor local de testes do Auto-Updater Loci Arena")
    parser.add_argument("--port", type=int, default=8081, help="Porta HTTP (padrao: 8081)")
    parser.add_argument("--version", default="0.9.9", help="Versao simulada do pacote .love (padrao: 0.9.9)")
    parser.add_argument("--notes", default="Build de teste OTA via mock_update_server.py", help="Notas da release")
    parser.add_argument("--throttle-kbps", type=float, default=600.0, help="Limite de banda em KB/s para visualizar barra de progresso (0 = ilimitado)")
    parser.add_argument("--corrupt-hash", action="store_true", help="Injeta SHA-256 incorreto para testar bloqueio de integridade")
    parser.add_argument("--fail-check", action="store_true", help="Retorna erro HTTP 503 em /version.json para testar fallback de rede")
    parser.add_argument("--fail-download", action="store_true", help="Retorna erro HTTP 500 em /game.love para testar erro de download")
    parser.add_argument("--min-native-abi", type=int, default=1, help="ABI nativa minima exigida (use 2 para testar aviso de novo APK)")
    parser.add_argument("--apk-url", default="", help="URL opcional de APK para teste de ABI nativa")
    args = parser.parse_args()

    repo_root = Path(__file__).resolve().parent.parent
    tmp_dir = Path(tempfile.mkdtemp(prefix="loci_ota_srv_"))

    try:
        info = build_test_package(repo_root, tmp_dir, args.version.lstrip("v"), args.notes)
        lan_ip = detect_lan_ip()

        ctx = {
            **info,
            "out_dir": tmp_dir,
            "port": args.port,
            "throttle_kbps": args.throttle_kbps,
            "corrupt_hash": args.corrupt_hash,
            "fail_check": args.fail_check,
            "fail_download": args.fail_download,
            "min_native_abi": args.min_native_abi,
            "apk_url": args.apk_url or f"http://{lan_ip}:{args.port}/loci-arena-{info['version']}.apk",
        }

        server = ThreadingHTTPServer(("0.0.0.0", args.port), make_handler(ctx))
        print("\n============================================================")
        print(f"  Loci Arena - Mock Update Server v{info['version']} ATIVO")
        print("============================================================")
        print(f"  Pacote .love : {info['size'] / 1024:.1f} KB | SHA-256: {info['sha256'][:16]}...")
        print(f"  URL Local PC : http://127.0.0.1:{args.port}/version.json")
        print(f"  URL Rede LAN : http://{lan_ip}:{args.port}/version.json")
        print(f"  GitHub Mock  : http://127.0.0.1:{args.port}/api/releases/latest")
        print("\n  Para testar no PC agora em outro terminal:")
        print(f"    LOCI_UPDATE_URL=http://127.0.0.1:{args.port}/version.json ./scripts/run_client.sh --connect-ui")
        print("  (Use Ctrl+C para encerrar o servidor de atualizacoes)\n")
        server.serve_forever()
    except KeyboardInterrupt:
        print("\n[MockUpdateServer] Encerrado.")
    finally:
        shutil.rmtree(tmp_dir, ignore_errors=True)


if __name__ == "__main__":
    main()
