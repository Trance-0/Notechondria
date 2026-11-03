"""Loopback CONNECT relay for the Docker daemon's existing proxy setting."""
import select
import socket
import socketserver


class ConnectProxy(socketserver.StreamRequestHandler):
    def handle(self):
        request = self.rfile.readline().decode().strip().split()
        if len(request) < 2:
            return
        while self.rfile.readline() not in (b"\r\n", b"\n", b""):
            pass
        if request[0] != 'CONNECT':
            self.wfile.write(b'HTTP/1.1 405 Method Not Allowed\r\n\r\n')
            return
        try:
            host, port = request[1].rsplit(':', 1)
            with socket.create_connection((host, int(port)), 30) as remote:
                self.wfile.write(b'HTTP/1.1 200 Connection Established\r\n\r\n')
                self.wfile.flush()
                while True:
                    ready, _, _ = select.select([self.connection, remote], [], [], 180)
                    if not ready:
                        return
                    for source in ready:
                        data = source.recv(65536)
                        if not data:
                            return
                        (remote if source is self.connection else self.connection).sendall(data)
        except OSError:
            return


class Server(socketserver.ThreadingTCPServer):
    allow_reuse_address = True
    daemon_threads = True


with Server(('127.0.0.1', 7890), ConnectProxy) as server:
    server.serve_forever()
