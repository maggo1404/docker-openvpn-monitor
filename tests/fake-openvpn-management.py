#!/usr/bin/env python3
"""Minimal fake of the OpenVPN management interface, used by the smoke tests.

Answers the commands openvpn-monitor sends (version, state, load-stats,
status 3, quit) with canned data for two connected clients. If
FAKE_OPENVPN_PASSWORD is set, the client must authenticate first.
"""
import os
import socketserver
import time

PORT = int(os.environ.get('FAKE_OPENVPN_PORT', '5555'))
PASSWORD = os.environ.get('FAKE_OPENVPN_PASSWORD', '')
NOW = int(time.time())


def lines(*rows):
    return ''.join(f'{row}\r\n' for row in rows)


VERSION = lines(
    'OpenVPN Version: OpenVPN 2.6.14 x86_64-pc-linux-gnu [SSL (OpenSSL)] [LZ4] [EPOLL] [MH/PKTINFO] [AEAD]',
    'Management Version: 5',
    'END',
)
STATE = lines(f'{NOW - 3600},CONNECTED,SUCCESS,10.8.0.1,,,,,', 'END')
LOAD_STATS = lines('SUCCESS: nclients=2,bytesin=556794,bytesout=1483013')
STATUS = lines(
    'TITLE\tOpenVPN 2.6.14 x86_64-pc-linux-gnu',
    f'TIME\t{time.strftime("%Y-%m-%d %H:%M:%S")}\t{NOW}',
    'HEADER\tCLIENT_LIST\tCommon Name\tReal Address\tVirtual Address\tVirtual IPv6 Address\t'
    'Bytes Received\tBytes Sent\tConnected Since\tConnected Since (time_t)\tUsername\tClient ID\t'
    'Peer ID\tData Channel Cipher',
    f'CLIENT_LIST\tsmoke-client-one\t192.168.1.10:51234\t10.8.0.6\t\t369528\t1216150\t-\t{NOW - 600}\t'
    'UNDEF\t0\t0\tAES-256-GCM',
    f'CLIENT_LIST\tsmoke-client-two\t192.168.1.11:51235\t10.8.0.7\t\t12345\t11615\t-\t{NOW - 300}\t'
    'smoke-user\t1\t1\tAES-256-GCM',
    'HEADER\tROUTING_TABLE\tVirtual Address\tCommon Name\tReal Address\tLast Ref\tLast Ref (time_t)',
    f'ROUTING_TABLE\t10.8.0.6\tsmoke-client-one\t192.168.1.10:51234\t-\t{NOW - 5}',
    f'ROUTING_TABLE\t10.8.0.7\tsmoke-client-two\t192.168.1.11:51235\t-\t{NOW - 5}',
    'GLOBAL_STATS\tMax bcast/mcast queue length\t0',
    'END',
)
RESPONSES = {'version': VERSION, 'state': STATE, 'load-stats': LOAD_STATS, 'status 3': STATUS}


class Handler(socketserver.StreamRequestHandler):
    def send(self, text):
        self.wfile.write(text.encode())
        self.wfile.flush()

    def handle(self):
        if PASSWORD:
            self.send('ENTER PASSWORD:')
            if self.rfile.readline().decode().strip() != PASSWORD:
                self.send(lines('ERROR: bad password'))
                return  # note: openvpn-monitor does not handle this case well
            self.send(lines('SUCCESS: password is correct'))
        self.send(lines(">INFO:OpenVPN Management Interface Version 5 -- type 'help' for more info"))
        for raw in self.rfile:
            command = raw.decode().strip()
            if command in ('quit', 'exit'):
                return
            self.send(RESPONSES.get(command, lines(f'ERROR: unknown command [{command}]')))


class Server(socketserver.ThreadingTCPServer):
    allow_reuse_address = True
    daemon_threads = True


if __name__ == '__main__':
    print(f'fake OpenVPN management interface listening on port {PORT}', flush=True)
    Server(('0.0.0.0', PORT), Handler).serve_forever()
