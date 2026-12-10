"""网关测试两端用的小工具。

serve：假公网。HTTP 回显对端地址和请求的 Host，并提供目录里的文件；UDP 回显对端地址。
udp：发一个数据报并打印应答，等不到应答就失败。
"""

import argparse
import http.server
import pathlib
import socket
import sys
import threading


def echo(sock: socket.socket) -> None:
    while True:
        _, peer = sock.recvfrom(2048)
        sock.sendto(peer[0].encode(), peer)


def serve(args: argparse.Namespace) -> None:
    root = pathlib.Path(args.root)

    class Handler(http.server.BaseHTTPRequestHandler):
        def do_GET(self) -> None:
            if self.path == "/whoami":
                body = f"{self.client_address[0]} {self.headers['Host']}\n".encode()
            elif (file := root / self.path.lstrip("/")).is_file():
                body = file.read_bytes()
            else:
                self.send_error(404)
                return
            self.send_response(200)
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)

    for address in args.udp:
        host, port = address.rsplit(":", 1)
        sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        # 绑到具体地址：应答的源地址必须是客户端发往的那一个。
        sock.bind((host, int(port)))
        threading.Thread(target=echo, args=(sock,), daemon=True).start()

    http.server.ThreadingHTTPServer(("", 80), Handler).serve_forever()


def udp(args: argparse.Namespace) -> None:
    sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    sock.settimeout(3)
    # connect 之后只收来自该地址和端口的数据报，和真实客户端一样。
    sock.connect((args.host, args.port))
    sock.send(b"ping")
    try:
        print(sock.recv(2048).decode())
    except OSError:
        sys.exit(f"no reply from {args.host}:{args.port}")


def main() -> None:
    parser = argparse.ArgumentParser()
    commands = parser.add_subparsers(required=True)

    command = commands.add_parser("serve")
    command.add_argument("root")
    command.add_argument("udp", nargs="*", metavar="ADDRESS:PORT")
    command.set_defaults(run=serve)

    command = commands.add_parser("udp")
    command.add_argument("host")
    command.add_argument("port", type=int)
    command.set_defaults(run=udp)

    args = parser.parse_args()
    args.run(args)


if __name__ == "__main__":
    main()
