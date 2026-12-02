
from pathlib import Path
from tempfile import TemporaryDirectory
import platform
import socket
import struct
import subprocess

text = Path('app/ios/Runner/WifiAwareController.swift').read_text()
body = text.split('  private nonisolated static func copyStreams', 1)[1].rsplit('\n}', 1)[0]
source = """import Foundation
import Network
enum Bridge {
  static func copyStreams""" + body + """
}
@main enum Main {
  static func main() async throws {
    let args = CommandLine.arguments
    let left = NWEndpoint.Port(rawValue: UInt16(args[1])!)!
    let right = NWEndpoint.Port(rawValue: UInt16(args[2])!)!
    let local = NWConnection(host: "127.0.0.1", port: left, using: .tcp)
    let remote = NetworkConnection(to: NWEndpoint.hostPort(host: "127.0.0.1", port: right)) { TCP() }
    local.start(queue: .global())
    let task = Task { await Bridge.copyStreams(local: local, remote: remote) }
    if args[3] == "cancel" {
      try await Task.sleep(for: .seconds(1))
      task.cancel()
    }
    await task.value
    local.cancel()
  }
}
"""

def listener():
    result = socket.socket()
    result.bind(('127.0.0.1', 0))
    result.listen()
    result.settimeout(10)
    return result

def run_mode(binary, mode):
    with listener() as left_server, listener() as right_server:
        with subprocess.Popen([str(binary), str(left_server.getsockname()[1]), str(right_server.getsockname()[1]), mode]) as process:
            try:
                with left_server.accept()[0] as left, right_server.accept()[0] as right:
                    left.settimeout(8)
                    right.settimeout(8)
                    if mode == 'half-close':
                        left.sendall(b'first')
                        left.shutdown(socket.SHUT_WR)
                        assert right.makefile('rb').read() == b'first'
                        right.sendall(b'reply')
                        right.shutdown(socket.SHUT_WR)
                        assert left.makefile('rb').read() == b'reply'
                    elif mode == 'cancel':
                        left.shutdown(socket.SHUT_WR)
                        assert right.recv(1) == b''
                    elif mode == 'reset':
                        right.setsockopt(socket.SOL_SOCKET, socket.SO_LINGER, struct.pack('ii', 1, 0))
                        right.close()
                    assert process.wait(timeout=8) == 0
                    print(mode, 'passed', flush=True)
            finally:
                if process.poll() is None:
                    process.kill()

with TemporaryDirectory() as directory:
    swift = Path(directory) / 'Bridge.swift'
    binary = Path(directory) / 'bridge'
    swift.write_text(source)
    subprocess.run(['xcrun', 'swiftc', '-parse-as-library', '-swift-version', '5', '-target',
                    platform.machine() + '-apple-macos26.0', str(swift), '-o', str(binary)], check=True)
    for mode in ('half-close', 'cancel', 'reset'):
        run_mode(binary, mode)
