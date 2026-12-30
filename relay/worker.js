// Phyle signaling relay — Cloudflare Worker + Durable Object.
//
// This is the ONLY server Phyle needs, and it is deliberately tiny:
// it introduces two peers by room code, then steps aside.
//
//   Receiver:  wss://<worker>/room/ABCD-1234?role=host   (waits)
//   Sender:    wss://<worker>/room/ABCD-1234?role=guest  (joins)
//
// When both are in the room, each gets {"t":"peer-joined"} and every
// JSON message from one is forwarded to the other. Those messages are
// WebRTC SDP offers/answers and ICE candidates ONLY. File bytes never
// pass through here — they go peer-to-peer over the encrypted WebRTC
// data channel. The relay cannot read files even in principle.
//
// Deploy free: see README.md in this folder.

const CODE_PATTERN = /^[A-Z]{4}-[0-9]{4}$/;

export default {
  async fetch(request, env) {
    const url = new URL(request.url);

    if (url.pathname === '/' || url.pathname === '/health') {
      return new Response('Phyle signaling relay. Rooms live at /room/ABCD-1234\n', {
        headers: { 'content-type': 'text/plain' },
      });
    }

    const match = url.pathname.match(/^\/room\/([^/]+)$/);
    if (!match) return new Response('Not found', { status: 404 });

    const code = decodeURIComponent(match[1]).toUpperCase();
    if (!CODE_PATTERN.test(code)) {
      return new Response('Invalid room code', { status: 400 });
    }
    if (request.headers.get('Upgrade') !== 'websocket') {
      return new Response('Expected a WebSocket upgrade', { status: 426 });
    }

    const role = url.searchParams.get('role');
    if (role !== 'host' && role !== 'guest') {
      return new Response('role must be host or guest', { status: 400 });
    }

    const id = env.PHYLE_ROOMS.idFromName(code);
    const room = env.PHYLE_ROOMS.get(id);
    return room.fetch(request);
  },
};

export class PhyleRoom {
  constructor(state, env) {
    this.state = state;
    this.env = env;
    // role -> WebSocket. At most one host and one guest per room.
    this.peers = new Map();
  }

  async fetch(request) {
    const url = new URL(request.url);
    const role = url.searchParams.get('role');

    const pair = new WebSocketPair();
    const [client, server] = Object.values(pair);
    server.accept();

    // A guest joining a room with no host typed a wrong/expired code.
    // Tell them immediately instead of letting them hang.
    if (role === 'guest' && !this.peers.has('host')) {
      server.send(JSON.stringify({
        t: 'error',
        message: 'No receiver is waiting with that code. Check the code and that Phyle is open on the Receive screen.',
      }));
      server.close(4404, 'no host');
      return new Response(null, { status: 101, webSocket: client });
    }

    // One socket per role; a reconnect replaces the stale one.
    const existing = this.peers.get(role);
    if (existing) {
      try { existing.close(4409, 'replaced'); } catch (_) {}
    }
    this.peers.set(role, server);

    const otherRole = role === 'host' ? 'guest' : 'host';
    const other = this.peers.get(otherRole);
    if (other) {
      const joined = JSON.stringify({ t: 'peer-joined' });
      try { other.send(joined); } catch (_) {}
      try { server.send(joined); } catch (_) {}
    }

    server.addEventListener('message', (event) => {
      const peer = this.peers.get(otherRole);
      if (peer) {
        try { peer.send(event.data); } catch (_) {}
      }
    });

    const cleanup = () => {
      if (this.peers.get(role) === server) {
        this.peers.delete(role);
        const peer = this.peers.get(otherRole);
        if (peer) {
          try { peer.send(JSON.stringify({ t: 'peer-left' })); } catch (_) {}
        }
      }
    };
    server.addEventListener('close', cleanup);
    server.addEventListener('error', cleanup);

    return new Response(null, { status: 101, webSocket: client });
  }
}
