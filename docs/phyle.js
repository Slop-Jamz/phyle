// Sends files from a web browser to a device running Phyle, or receives
// them from one (links that end in #get=CODE).
//
// Speaks the same language as the app: pairing is lib/signaling/
// auto_signaling.dart, the transfer is lib/transfer/transfer_engine.dart.
// Keep them in step. No libraries, no server of our own.
'use strict';

const BROKERS = [
  'wss://broker.emqx.io:8084/mqtt',
  'wss://broker.hivemq.com:8884/mqtt',
  'wss://test.mosquitto.org:8081/mqtt',
];
const ICE_SERVERS = [
  { urls: ['stun:stun.l.google.com:19302', 'stun:stun1.l.google.com:19302'] },
];
const MAX_TEXT = 1024 * 1024; // longer text arrives as a file
// A browser holds a download in memory until it is saved. Keep in step with
// maxBrowserBytes in lib/config.dart.
const MAX_DOWNLOAD = 500 * 1024 * 1024;
const MAX_CHUNK = 256 * 1024;
const HIGH_WATER = 8 * 1024 * 1024;
const LOW_WATER = 2 * 1024 * 1024;

const utf8 = new TextEncoder();
const text = new TextDecoder();
const sleep = (ms) => new Promise((done) => setTimeout(done, ms));

/** An error whose message is meant for the person using the page. */
class Problem extends Error {}

/** The devices found each other, but no direct link opened. */
class NoLink extends Problem {}

function normalizeCode(input) {
  const cleaned = input.toUpperCase().replace(/[^A-Z0-9]/g, '');
  return /^[A-Z]{4}[0-9]{4}$/.test(cleaned)
    ? `${cleaned.slice(0, 4)}-${cleaned.slice(4)}`
    : null;
}

/** What the code box shows after an edit: capitals, the dash, 8 characters.
 *  Keep in step with lib/ui/code_formatter.dart. Returns [text, cursor]. */
function formatCode(before, text, cursor) {
  const clean = (s) => s.toUpperCase().replace(/[^A-Z0-9]/g, '');
  const cleaned = clean(text);
  if (cleaned.length > 8) {
    // Pasted with something around it, such as the whole link.
    const found = /(?<![A-Z0-9])([A-Z]{4})[\s-]?([0-9]{4})(?![A-Z0-9])/.exec(text.toUpperCase());
    if (found) return [`${found[1]}-${found[2]}`, 9];
    return [before, Math.min(cursor - 1, before.length)]; // already full
  }
  const growing = text.length > before.length;
  // While deleting, the dash goes too; else backspace would get stuck on it.
  const dash = cleaned.length > 4 || (cleaned.length === 4 && growing);
  const at = clean(text.slice(0, cursor)).length;
  return [
    dash ? `${cleaned.slice(0, 4)}-${cleaned.slice(4)}` : cleaned,
    at + (dash && (at > 4 || (at === 4 && growing)) ? 1 : 0),
  ];
}

// ---------------------------------------------------------------- pairing

function concat(...parts) {
  const out = new Uint8Array(parts.reduce((n, p) => n + p.length, 0));
  let at = 0;
  for (const part of parts) {
    out.set(part, at);
    at += part.length;
  }
  return out;
}

function mqttString(s) {
  const bytes = utf8.encode(s);
  return concat([bytes.length >> 8, bytes.length & 255], bytes);
}

function mqttPacket(header, body) {
  const length = [];
  let n = body.length;
  do {
    length.push((n & 127) | (n > 127 ? 128 : 0));
    n >>= 7;
  } while (n > 0);
  return concat([header], length, body);
}

/** One broker connection: subscribes to a topic, publishes to others. */
class Mqtt {
  constructor(url, topic, onReady, onPayload) {
    this.ready = false;
    let buffer = new Uint8Array(0);
    this.socket = new WebSocket(url, 'mqtt');
    this.socket.binaryType = 'arraybuffer';
    this.closed = new Promise((done) => {
      this.socket.onclose = () => {
        this.ready = false;
        clearInterval(this.ping);
        done();
      };
    });
    this.socket.onopen = () => {
      const id = `phyle${[...crypto.getRandomValues(new Uint8Array(8))]
        .map((b) => b.toString(16).padStart(2, '0')).join('')}`;
      this.socket.send(mqttPacket(0x10,
        concat(mqttString('MQTT'), [4, 2, 0, 30], mqttString(id))));
      this.socket.send(mqttPacket(0x82, concat([0, 1], mqttString(topic), [0])));
      this.ping = setInterval(() => this.socket.send(mqttPacket(0xc0, [])), 15000);
    };
    // MQTT packets need not line up with WebSocket frames.
    this.socket.onmessage = (event) => {
      buffer = concat(buffer, new Uint8Array(event.data));
      for (;;) {
        let length = 0, shift = 0, at = 1, complete = false;
        while (at < buffer.length && shift <= 21) {
          const digit = buffer[at++];
          length |= (digit & 127) << shift;
          shift += 7;
          if (!(digit & 128)) {
            complete = true;
            break;
          }
        }
        if (length > 256 * 1024 || (!complete && shift > 21)) return this.close();
        if (!complete || at + length > buffer.length) return;
        const type = buffer[0] >> 4;
        const body = buffer.slice(at, at + length);
        buffer = buffer.slice(at + length);
        if (type === 2 && body[1] !== 0) return this.close();
        if (type === 9) {
          if (body[2] === 0x80) return this.close();
          this.ready = true;
          onReady();
        }
        if (type === 3) onPayload(body.slice(2 + (body[0] << 8 | body[1])));
      }
    };
  }

  publish(topic, payload) {
    if (this.ready && this.socket.readyState === WebSocket.OPEN) {
      this.socket.send(mqttPacket(0x30, concat(mqttString(topic), payload)));
    }
  }

  close() {
    this.socket.close();
  }
}

/** Meets the receiver on the public brokers, under a topic and key derived
 *  from the code. The brokers only ever see encrypted introductions. */
class Meeting {
  constructor(code, onMessage) {
    this.code = code;
    this.onMessage = onMessage;
    this.me = btoa(String.fromCharCode(...crypto.getRandomValues(new Uint8Array(12))));
    this.peer = null;
    this.sent = [];
    this.seen = new Set();
    this.sockets = new Set();
    this.reachedBroker = false;
    this.closed = false;
    this.joined = new Promise((done) => (this.join = done));
  }

  async open() {
    const password = await crypto.subtle.importKey(
      'raw', utf8.encode(this.code), 'PBKDF2', false, ['deriveBits']);
    const secret = new Uint8Array(await crypto.subtle.deriveBits({
      name: 'PBKDF2', hash: 'SHA-256', iterations: 60000,
      salt: utf8.encode('phyle-pairing-v1'),
    }, password, 384));
    const room = [...secret.slice(0, 16)]
      .map((b) => b.toString(16).padStart(2, '0')).join('');
    this.toHost = `phyle/v1/${room}/host`;
    this.toGuest = `phyle/v1/${room}/guest`;
    this.key = await crypto.subtle.importKey(
      'raw', secret.slice(16), 'AES-GCM', false, ['encrypt', 'decrypt']);
    if (this.closed) return;
    for (const url of BROKERS) this.stayConnected(url);
    let repeats = 0;
    this.repeat = setInterval(() => {
      if (!this.peer) return this.publish({ hello: true });
      // Brokers may drop messages; repeat ours while the peers connect.
      for (const message of this.sent) this.publish(message);
      if (++repeats >= 15) clearInterval(this.repeat);
    }, 2000);
  }

  async stayConnected(url) {
    while (!this.closed) {
      try {
        const socket = new Mqtt(url, this.toGuest, () => {
          this.reachedBroker = true;
          if (!this.peer) this.publish({ hello: true });
        }, (payload) => this.receive(payload));
        this.sockets.add(socket);
        await socket.closed;
        this.sockets.delete(socket);
      } catch { /* blocked; the other brokers carry on */ }
      await sleep(3000);
    }
  }

  send(message) {
    const numbered = { m: JSON.stringify(message), n: this.sent.length };
    this.sent.push(numbered);
    this.publish(numbered);
  }

  async publish(message) {
    const nonce = crypto.getRandomValues(new Uint8Array(12));
    const clear = { ...message, from: this.me };
    if (this.peer) clear.to = this.peer;
    const box = await crypto.subtle.encrypt(
      { name: 'AES-GCM', iv: nonce, additionalData: utf8.encode(this.toHost) },
      this.key, utf8.encode(JSON.stringify(clear)));
    const payload = concat(nonce, new Uint8Array(box));
    for (const socket of this.sockets) socket.publish(this.toHost, payload);
  }

  async receive(payload) {
    let message;
    try {
      message = JSON.parse(text.decode(await crypto.subtle.decrypt(
        { name: 'AES-GCM', iv: payload.slice(0, 12), additionalData: utf8.encode(this.toGuest) },
        this.key, payload.slice(12))));
    } catch {
      return; // Not from someone who knows the code.
    }
    if (this.closed || !message.from || message.to !== this.me) return;
    if (this.peer && this.peer !== message.from) return;
    if (!this.peer) {
      this.peer = message.from;
      this.join();
    }
    if (Number.isInteger(message.n) && !this.seen.has(message.n)) {
      this.seen.add(message.n);
      this.onMessage(JSON.parse(message.m));
    }
  }

  close() {
    this.closed = true;
    clearInterval(this.repeat);
    for (const socket of this.sockets) socket.close();
  }
}

// ------------------------------------------------------------- connection

/** The encrypted direct connection to the receiver. */
class Peer {
  constructor(code, { receiving = false } = {}) {
    this.receiving = receiving;
    this.incoming = null; // the file arriving now
    this.arrived = [];
    this.received = 0; // bytes
    this.inbox = [];
    this.gone = false;
    this.cancelled = false; // by us
    this.waiters = new Set();
    this.remoteReady = false;
    this.findings = 'nothing reported';
    this.early = [];
    this.meeting = new Meeting(code, (m) => this.introduce(m).catch(() => {}));
    this.pc = new RTCPeerConnection({ iceServers: ICE_SERVERS });
    this.pc.onicecandidate = ({ candidate }) => {
      if (candidate && candidate.candidate) {
        this.meeting.send({
          t: 'ice', candidate: candidate.candidate,
          sdpMid: candidate.sdpMid, sdpMLineIndex: candidate.sdpMLineIndex,
        });
      }
    };
    this.pc.onconnectionstatechange = () => {
      if (['failed', 'closed'].includes(this.pc.connectionState)) this.lost();
    };
  }

  /** Keeps count of how far the direct link gets, and whether this browser
   *  may use the local network. Counts only, never addresses. */
  async observe() {
    try {
      const rows = [...(await this.pc.getStats()).values()];
      const pairs = rows.filter((r) => r.type === 'candidate-pair');
      if (pairs.length) {
        const sum = (key) => pairs.reduce((n, p) => n + (p[key] || 0), 0);
        this.checks = `${pairs.length} routes, sent ${sum('requestsSent')}, heard ${
          sum('requestsReceived') + sum('responsesReceived')}`;
      }
    } catch { /* not supported */ }
    if (this.local) return;
    // Browsers disagree on the name; unknown ones throw.
    for (const name of ['local-network', 'local-network-access']) {
      try {
        this.local = (await navigator.permissions.query({ name })).state;
        break;
      } catch { /* try the next */ }
    }
    this.local ||= 'unknown';
  }

  /** What to report when this fails. Holds no addresses and no code. */
  summary() {
    const kinds = (sdp) => {
      const found = [...(sdp || '').matchAll(/^a=candidate:\S+ \d+ (\S+) \d+ (\S+) \d+ typ (\S+)/gm)]
        .map(([, protocol, address, type]) => `${type}/${protocol.toLowerCase()}${
          address.endsWith('.local') ? '/hidden' : address.includes(':') ? '/v6' : ''}`);
      return [...new Set(found)].sort().join(' ') || 'none';
    };
    return [
      `pairing ${this.meeting.reachedBroker ? 'online' : 'offline'}`,
      `device ${this.meeting.peer ? 'found' : 'not found'}`,
      `answer ${this.remoteReady ? 'yes' : 'no'}`,
      `ours: ${kinds(this.pc.localDescription?.sdp)}`,
      `theirs: ${kinds(this.pc.remoteDescription?.sdp)}`,
      `link ${this.pc.iceConnectionState}`,
      `checks: ${this.checks || 'none'}`,
      `local access: ${this.local || 'unknown'}`,
      `Android ${/Android (\d+)/.exec(navigator.userAgent)?.[1] || 'no'}`,
      `other device: ${this.findings}`,
    ].join(' · ');
  }

  lost() {
    this.gone = true;
    this.wake();
  }

  wake() {
    for (const waiter of this.waiters) waiter();
  }

  async introduce(message) {
    if (message.t === 'answer') {
      await this.pc.setRemoteDescription({ type: 'answer', sdp: message.sdp });
      this.remoteReady = true;
      for (const c of this.early) await this.pc.addIceCandidate(c).catch(() => {});
    } else if (message.t === 'ice') {
      const c = {
        candidate: message.candidate, sdpMid: message.sdpMid,
        sdpMLineIndex: message.sdpMLineIndex,
      };
      if (this.remoteReady) await this.pc.addIceCandidate(c);
      else this.early.push(c);
    } else if (message.t === 'findings') {
      this.findings = String(message.text).slice(0, 100);
    }
  }

  /** Waits until [ready] is true; throws on cancel, disconnect, timeout. */
  async until(ready, ms, onTimeout) {
    const end = Date.now() + ms;
    for (;;) {
      if (this.cancelled) throw new Problem('Transfer cancelled.');
      if (this.inbox.some((m) => m.t === 'cancel')) {
        throw new Problem('The other device cancelled the transfer.');
      }
      if (ready()) return;
      if (this.gone) throw new Problem('The other device disconnected.');
      if (Date.now() > end) throw new Problem(onTimeout());
      await new Promise((done) => {
        const finish = () => {
          clearTimeout(timer);
          this.waiters.delete(finish);
          done();
        };
        const timer = setTimeout(finish, 500);
        this.waiters.add(finish);
      });
    }
  }

  async connect() {
    this.meeting.joined.then(() => this.wake());
    await this.meeting.open();
    await this.until(() => this.meeting.peer, 25000, () => this.meeting.reachedBroker
      ? this.receiving ? 'This link is no longer active. On the other device, press Show QR code again and scan the new one.'
      : 'No device is waiting with that code. Codes change after every transfer, so check the Receive screen for the current one.'
      : 'Could not reach the pairing service. Check your internet connection, or try another network.');
    const channel = this.channel = this.pc.createDataChannel('phyle', { ordered: true });
    channel.binaryType = 'arraybuffer';
    channel.bufferedAmountLowThreshold = LOW_WATER;
    channel.onopen = channel.onbufferedamountlow = () => this.wake();
    channel.onclose = () => this.lost();
    channel.onmessage = ({ data }) => {
      if (typeof data !== 'string') return this.store(data);
      let message;
      try {
        message = JSON.parse(data);
      } catch {
        return;
      }
      // File data follows at once, so these cannot wait their turn.
      if (this.receiving && message.t === 'file-start') {
        this.incoming = { size: message.size, got: 0, parts: [], loose: [], looseBytes: 0 };
      } else if (this.receiving && message.t === 'file-end') {
        if (this.incoming) this.arrived.push(this.incoming);
        this.incoming = null;
      } else {
        this.inbox.push(message);
      }
      this.wake();
    };
    const offer = await this.pc.createOffer();
    await this.pc.setLocalDescription(offer);
    this.meeting.send({ t: 'offer', sdp: offer.sdp });
    this.observer = setInterval(() => this.observe(), 1000);
    try {
      await this.until(() => channel.readyState === 'open', 45000, () => '');
    } catch (e) {
      if (this.cancelled) throw e;
      await this.observe();
      throw new NoLink('Could not connect directly to the other device. Some networks block this. Try a different Wi-Fi or mobile data.');
    } finally {
      clearInterval(this.observer);
    }
    this.chunk = Math.min(MAX_CHUNK, this.pc.sctp?.maxMessageSize || 65536);
  }

  /** Adds data to the arriving file. Blobs let the browser move it to disk. */
  store(data) {
    const file = this.incoming;
    if (!file) return;
    file.got += data.byteLength;
    if (file.got > file.size) return this.lost(); // more than announced
    file.loose.push(data);
    file.looseBytes += data.byteLength;
    if (file.looseBytes >= 8 * 1024 * 1024) {
      file.parts.push(new Blob(file.loose));
      file.loose = [];
      file.looseBytes = 0;
    }
    this.received += data.byteLength;
    this.onData?.(this.received);
  }

  tell(message) {
    this.channel.send(JSON.stringify(message));
  }

  async reply(ms) {
    await this.until(() => this.inbox.length, ms,
      () => 'The other device stopped responding.');
    return this.inbox.shift();
  }

  async sendData(bytes) {
    if (this.channel.bufferedAmount > HIGH_WATER) {
      await this.until(() => this.channel.bufferedAmount <= LOW_WATER, 120000,
        () => 'The connection stalled.');
    }
    if (this.gone) throw new Problem('The other device disconnected.');
    this.channel.send(bytes);
  }

  async close() {
    // Let a last message (cancel) leave before tearing down.
    for (let i = 0; i < 20 && this.channel?.readyState === 'open' &&
        this.channel.bufferedAmount > 0; i++) await sleep(50);
    await sleep(200);
    this.meeting.close();
    this.pc.close();
  }
}

/** Android can keep a browser away from devices on the same Wi-Fi. The page
 *  cannot tell for sure, so this is advice for when the link failed. */
function localNetworkHelp(ua = navigator.userAgent) {
  if (!/Android/.test(ua)) return '';
  const browser = /Firefox/.test(ua) ? 'Firefox' : /SamsungBrowser/.test(ua) ? 'Samsung Internet'
    : /EdgA/.test(ua) ? 'Edge' : /OPR/.test(ua) ? 'Opera' : /Chrome/.test(ua) ? 'Chrome' : 'your browser';
  return `On the same Wi-Fi as the other device? Android may be keeping ${browser} away from it. `
    + `Open Settings → Apps → ${browser} → Permissions and allow "Nearby devices" or "Local network". `
    + 'If the browser itself asks about local devices, tap Allow. Then try again.\n\n';
}

function deviceName() {
  const ua = navigator.userAgent;
  const kind = /iPhone/.test(ua) ? 'iPhone' : /iPad/.test(ua) ? 'iPad'
    : /Android/.test(ua) ? 'Android phone' : /Windows/.test(ua) ? 'Windows PC'
    : /CrOS/.test(ua) ? 'Chromebook' : /Mac/.test(ua) ? 'Mac'
    : /Linux/.test(ua) ? 'Linux PC' : 'Someone';
  return `${kind} (web browser)`;
}

async function sendAll(peer, files, onProgress) {
  peer.tell({
    t: 'offer', from: deviceName(),
    files: files.map((f) => ({
      name: f.name, size: f.size,
      ...(f.isText && f.size <= MAX_TEXT ? { text: true } : {}),
    })),
  });
  const answer = await peer.reply(10 * 60 * 1000);
  if (answer.t === 'decline') throw new Problem('The other device declined the files.');
  if (answer.t !== 'accept') throw new Error(`unexpected ${answer.t}`);
  let done = 0;
  // The other device may ask for a slower transfer, in bytes per second.
  const limit = answer.limit > 0 ? answer.limit : 0;
  const chunk = limit ? Math.min(peer.chunk, Math.max(16384, Math.floor(limit / 10))) : peer.chunk;
  let due = performance.now();
  for (const [index, file] of files.entries()) {
    peer.tell({ t: 'file-start', name: file.name, size: file.size });
    // Read ahead in larger blocks: much faster than one read per message.
    const block = 16 * peer.chunk;
    const read = (at) => {
      const reading = file.slice(at, at + block).arrayBuffer();
      reading.catch(() => {}); // reported when awaited
      return reading;
    };
    let next = read(0);
    for (let at = 0; at < file.size; at += block) {
      let bytes;
      try {
        bytes = await next;
      } catch {
        throw new Problem(`Could not read ${file.name}. Was it moved or changed?`);
      }
      next = at + block < file.size ? read(at + block) : null;
      for (let i = 0; i < bytes.byteLength; i += chunk) {
        if (peer.cancelled || peer.inbox.length) await peer.until(() => true, 0);
        const part = new Uint8Array(bytes, i, Math.min(chunk, bytes.byteLength - i));
        if (limit) {
          const now = performance.now();
          due = Math.max(due, now - 1200); // background tabs wake once a second
          if (due > now) await sleep(due - now);
          due += part.length * 1000 / limit;
        }
        await peer.sendData(part);
        done += part.length;
        onProgress(index, Math.max(0, done - peer.channel.bufferedAmount));
      }
    }
    peer.tell({ t: 'file-end' });
    const saved = await peer.reply(10 * 60 * 1000);
    if (saved.t !== 'file-saved') throw new Error(`unexpected ${saved.t}`);
    onProgress(index, done);
  }
  peer.tell({ t: 'all-done' });
  // The files are saved already; a lost goodbye is not a failure.
  await peer.reply(5000).catch(() => {});
}

/** Types the browser can preview or share. Others stay plain data, so a
 *  received page or script can never run here. */
const TYPES = {
  jpg: 'image/jpeg', jpeg: 'image/jpeg', png: 'image/png', gif: 'image/gif',
  webp: 'image/webp', heic: 'image/heic', mp4: 'video/mp4', mov: 'video/quicktime',
  webm: 'video/webm', mp3: 'audio/mpeg', m4a: 'audio/mp4', wav: 'audio/wav',
  pdf: 'application/pdf', txt: 'text/plain', csv: 'text/csv', zip: 'application/zip',
};

/** Returns the received files; text has a `text` property instead of data. */
async function receiveAll(peer, decide, onProgress) {
  const listed = [];
  let offer = await peer.reply(30000);
  while (offer.t === 'offer-part' && listed.length < 500000) {
    listed.push(...offer.files);
    offer = await peer.reply(30000);
  }
  if (offer.t !== 'offer' || !Array.isArray(offer.files)) throw new Error('no offer');
  const items = [...listed, ...offer.files].map((f) => ({
    name: String(f.name || 'file').split(/[/\\\\]/).pop() || 'file',
    size: Math.max(0, Number(f.size) || 0),
    isText: f.text === true && f.size <= MAX_TEXT,
  }));
  const total = items.reduce((n, f) => n + f.size, 0);
  if (total > MAX_DOWNLOAD) {
    peer.tell({ t: 'decline' });
    throw new Problem(`That is ${formatBytes(total)}. A browser can take up to ${formatBytes(MAX_DOWNLOAD)} at a time. For more, use Phyle on both devices.`);
  }
  let answer = null;
  decide(String(offer.from || 'Someone'), items, total, (yes) => {
    answer = yes;
    peer.wake();
  });
  await peer.until(() => answer !== null, 10 * 60 * 1000, () => 'Nobody answered in time.');
  if (!answer) {
    peer.tell({ t: 'decline' });
    return null;
  }
  let index = 0;
  peer.onData = (done) => onProgress(items[index], done, total);
  onProgress(items[0], 0, total);
  peer.tell({ t: 'accept' });
  for (; index < items.length; index++) {
    const item = items[index];
    while (peer.arrived.length <= index) {
      const before = peer.received;
      await peer.until(() => peer.arrived.length > index || peer.received !== before,
        60000, () => 'The connection stalled.');
    }
    const got = peer.arrived[index];
    if (got.got !== item.size) throw new Problem(`${item.name} arrived incomplete.`);
    const type = TYPES[item.name.split('.').pop().toLowerCase()] || 'application/octet-stream';
    const data = new File([...got.parts, ...got.loose], item.name, { type });
    peer.arrived[index] = {};
    if (item.isText) item.text = await data.text();
    else item.data = data;
    peer.tell({ t: 'file-saved', name: item.name });
  }
  // Everything is here already; a lost goodbye is not a failure.
  await peer.reply(10000).then(() => peer.tell({ t: 'done-ack' })).catch(() => {});
  return items;
}

// ------------------------------------------------------------------- page

const $ = (id) => document.getElementById(id);
let files = [];
let sendText = false; // which of the two tabs is open
let fromLink = false; // the code came with the link, so no need to type it
let active = null;
let getCode = null; // set when the link is for receiving
let unsaved = false;

function formatBytes(n) {
  if (n < 1024) return `${n} B`;
  let unit = -1;
  do {
    n /= 1024;
    unit++;
  } while (n >= 1024 && unit < 3);
  return `${n.toFixed(n >= 100 ? 0 : 1)} ${['KB', 'MB', 'GB', 'TB'][unit]}`;
}

/** "2 files", "text" or "1 file and text". */
function describe(items) {
  const texts = items.filter((f) => f.isText).length;
  const count = items.length - texts;
  return [count ? `${count} file${count === 1 ? '' : 's'}` : '', texts ? 'text' : '']
    .filter(Boolean).join(' and ');
}

/** What is on screen is what goes: the files or the text. */
function outgoing() {
  if (!sendText) return [...files];
  if (!$('text').value.trim()) return [];
  const text = new File([$('text').value], 'Text.txt', { type: 'text/plain' });
  text.isText = true;
  return [text];
}

/** The boxes under the invisible code field, and what it still needs. */
function renderCode() {
  const typed = $('code').value.toUpperCase().replace(/[^A-Z0-9]/g, '').slice(0, 8);
  const wrong = [...typed].findIndex((c, i) => /[0-9]/.test(c) !== i >= 4);
  $('boxes').replaceChildren(...[...'ABCD-1234'].map((example, at) => {
    if (example === '-') return Object.assign(document.createElement('s'), { textContent: '–' });
    const i = at > 4 ? at - 1 : at;
    const box = Object.assign(document.createElement('i'), { textContent: typed[i] ?? example });
    box.classList.toggle('empty', i >= typed.length);
    box.classList.toggle('bad', i === wrong);
    box.classList.toggle('next', i === Math.min(typed.length, 7));
    return box;
  }));
  const left = 8 - typed.length;
  $('hint').classList.toggle('bad', wrong >= 0);
  $('hint').textContent = wrong >= 0 ? 'Codes are 4 letters, then 4 numbers.'
    : left === 8 ? "It's on the Receive screen in Phyle."
      : left ? `${left} more character${left === 1 ? '' : 's'} to go` : 'Code complete';
  $('to').hidden = !fromLink;
  $('enter').hidden = fromLink;
  $('to-code').textContent = $('code').value;
}

function render() {
  $('list').hidden = !files.length;
  $('list').replaceChildren(...files.map((file, i) => {
    const row = document.createElement('li');
    const name = Object.assign(document.createElement('span'), { className: 'name', textContent: file.name });
    const size = Object.assign(document.createElement('span'), { className: 'size', textContent: formatBytes(file.size) });
    const remove = Object.assign(document.createElement('button'), { className: 'x', type: 'button', textContent: '×' });
    remove.setAttribute('aria-label', `Remove ${file.name}`);
    remove.onclick = () => {
      files.splice(i, 1);
      render();
    };
    row.append(name, size, remove);
    return row;
  }));
  $('drop').classList.toggle('more', files.length > 0);
  $('choose').textContent = files.length ? 'Add more files' : 'Choose files';
  $('files').hidden = sendText;
  $('text').hidden = !sendText;
  $('tab-files').setAttribute('aria-pressed', String(!sendText));
  $('tab-text').setAttribute('aria-pressed', String(sendText));
  renderCode();
  const items = outgoing();
  const code = normalizeCode($('code').value);
  $('missing').hidden = items.length > 0 && !!code;
  $('missing').textContent = items.length ? 'Enter the code from the other device.'
    : sendText ? 'Type or paste some text first.' : 'Choose files to send first.';
  // Only there when it can be used.
  $('send').hidden = !items.length || !code || $('form').hidden;
  $('send').textContent = `Send ${describe(items)}`;
}

function addFiles(list) {
  for (const file of list) {
    if (!files.some((f) => f.name === file.name && f.size === file.size &&
        f.lastModified === file.lastModified)) files.push(file);
  }
  render();
}

function show(title, detail = '', { fraction = null, state = 'busy' } = {}) {
  $('form').hidden = $('send').hidden = true;
  $('status').hidden = false;
  if ($('title').textContent !== title) $('title').textContent = title;
  $('title').classList.toggle('bad', state === 'bad');
  $('title').classList.toggle('good', state === 'done');
  $('detail').textContent = detail;
  $('bar').hidden = fraction === null;
  if (fraction !== null) $('bar').value = fraction;
  $('cancel').hidden = $('stay').hidden = state !== 'busy';
  $('again').hidden = state === 'busy';
  $('again').textContent = state === 'done' ? 'Send more' : 'Try again';
  $('received').hidden = $('accept').hidden = $('decline').hidden = true;
}

function saveFile(file) {
  const link = document.createElement('a');
  link.href = URL.createObjectURL(file);
  link.download = file.name;
  link.click();
  setTimeout(() => URL.revokeObjectURL(link.href), 10 * 60 * 1000);
}

function showReceived(items) {
  const data = items.filter((f) => f.data).map((f) => f.data);
  show(`Received ${describe(items)}`, data.length ? 'Save before you close this page.' : '', { state: 'done' });
  unsaved = data.length > 0;
  $('again').hidden = true;
  const button = (label, plain, action) => {
    const b = Object.assign(document.createElement('button'), { type: 'button', textContent: label, className: plain ? 'go plain' : 'go' });
    b.onclick = () => action(b);
    return b;
  };
  const parts = [];
  for (const item of items.filter((f) => f.isText)) {
    const card = Object.assign(document.createElement('div'), { className: 'card' });
    card.append(Object.assign(document.createElement('div'), { id: 'got', textContent: item.text }));
    parts.push(card, button('Copy text', data.length > 0, async (b) => {
      try {
        await navigator.clipboard.writeText(item.text);
        b.textContent = 'Copied';
      } catch {
        getSelection().selectAllChildren(card);
        b.textContent = 'Selected. Copy it from the menu';
      }
      setTimeout(() => (b.textContent = 'Copy text'), 2500);
    }));
  }
  if (data.length) {
    const list = document.createElement('ul');
    list.append(...data.map((file) => {
      const row = document.createElement('li');
      const save = Object.assign(document.createElement('button'), { type: 'button', className: 'x save', textContent: 'Save' });
      save.style.cssText = 'width:auto;padding:0 10px;font-size:16px';
      save.setAttribute('aria-label', `Save ${file.name}`);
      save.onclick = () => {
        saveFile(file);
        if (data.length === 1) unsaved = false;
      };
      row.append(Object.assign(document.createElement('span'), { className: 'name', textContent: file.name }),
        Object.assign(document.createElement('span'), { className: 'size', textContent: formatBytes(file.size) }), save);
      return row;
    }));
    parts.push(list);
    if (data.length > 1) {
      parts.push(button('Save all', false, async () => {
        for (const file of data) {
          saveFile(file);
          await sleep(400); // browsers drop downloads that start together
        }
        unsaved = false;
      }));
    }
    if (navigator.canShare?.({ files: data })) {
      const photos = data.every((f) => /^(image|video)/.test(f.type));
      parts.push(button(photos ? 'Share or save to Photos' : 'Share', true, () =>
        navigator.share({ files: data }).then(() => (unsaved = false)).catch(() => {})));
    }
  }
  $('received').replaceChildren(...parts);
  $('received').hidden = false;
}

/** Holds the screen on: phones pause pages when it turns off. */
function keepAwake() {
  let screen = null;
  const ask = async () => {
    if (active && document.visibilityState === 'visible') {
      screen = await navigator.wakeLock?.request('screen').catch(() => null);
    }
  };
  ask();
  document.addEventListener('visibilitychange', ask);
  return () => {
    document.removeEventListener('visibilitychange', ask);
    screen?.release().catch(() => {});
  };
}

function showFailure(e) {
  console.error(e);
  try {
    if (active && !active.gone && active.channel?.readyState === 'open') active.tell({ t: 'cancel' });
  } catch { /* already gone */ }
  show(e instanceof Problem ? e.message : 'Something went wrong. Please try again.',
    active && !active.cancelled
      ? `${e instanceof NoLink ? localNetworkHelp() : ''}Details: ${active.summary()}` : '', { state: 'bad' });
}

async function receive() {
  if (active) return;
  show('Connecting…', 'Looking for the other device');
  const peer = active = new Peer(getCode, { receiving: true });
  const sleepAgain = keepAwake();
  try {
    await peer.connect();
    show('Connected', 'Waiting for the details…');
    let shown = 0;
    const items = await receiveAll(peer, (from, offered, total, answer) => {
      const names = offered.map((f) => (f.isText ? 'Text' : f.name));
      show(`${from} wants to send you ${describe(offered)}`,
        `${names.slice(0, 8).join('\n')}${names.length > 8 ? `\nand ${names.length - 8} more` : ''}\n${formatBytes(total)}`);
      $('cancel').hidden = true;
      $('accept').hidden = $('decline').hidden = false;
      $('accept').onclick = () => answer(true);
      $('decline').onclick = () => answer(false);
    }, (item, done, total) => {
      const now = performance.now();
      if (now - shown < 150 && done < total) return;
      shown = now;
      show(`Receiving ${item.isText ? 'text' : item.name}`, `${formatBytes(done)} of ${formatBytes(total)}`,
        { fraction: total ? done / total : 1 });
    });
    if (items) {
      showReceived(items);
    } else {
      show('Declined', 'Nothing was downloaded.', { state: 'done' });
      $('again').hidden = true;
    }
  } catch (e) {
    showFailure(e);
  } finally {
    active = null;
    sleepAgain();
    peer.close();
  }
}

async function start() {
  const code = normalizeCode($('code').value);
  const sending = outgoing();
  if (active || !code || !sending.length) return;
  const total = sending.reduce((n, f) => n + f.size, 0);
  let sleepAgain = () => {};
  show('Connecting…', `Looking for ${code}`);
  try {
    active = new Peer(code);
    const peer = active;
    sleepAgain = keepAwake();
    await peer.connect();
    show('Waiting for them to accept…', `${describe(sending)}, ${formatBytes(total)}`);
    let shown = 0, marks = [];
    await sendAll(peer, sending, (index, done) => {
      const now = performance.now();
      if (now - shown < 150 && done < total) return;
      shown = now;
      marks.push([now, done]);
      marks = marks.filter(([at]) => now - at < 3000);
      const [at, bytes] = marks[0];
      const speed = now > at ? (done - bytes) / (now - at) * 1000 : 0;
      show(`Sending ${sending[index].isText ? 'text' : sending[index].name}`,
        `${formatBytes(done)} of ${formatBytes(total)}${speed > 0 ? ` · ${formatBytes(speed)}/s` : ''}`,
        { fraction: total ? done / total : 1 });
    });
    show(`Sent ${describe(sending)}`,
      'Everything arrived safely. To send more, use the new code on the other device.', { state: 'done' });
    files = [];
    $('text').value = '';
    $('code').value = '';
    fromLink = false;
    history.replaceState(null, '', location.pathname);
  } catch (e) {
    showFailure(e);
  } finally {
    const peer = active;
    active = null;
    sleepAgain();
    peer?.close();
  }
}

function readLink() {
  const link = decodeURIComponent(location.hash.slice(1));
  if (active) return;
  getCode = link.startsWith('get=') ? normalizeCode(link.slice(4)) : null;
  $('heading').textContent = getCode ? 'Receive files or text' : 'Send files or text';
  if (getCode) {
    receive();
    return;
  }
  const code = normalizeCode(link);
  if (code && !active) {
    $('code').value = code;
    fromLink = true;
    $('status').hidden = true;
    $('form').hidden = false;
    render();
  }
}

$('drop').onclick = () => $('picker').click();
$('picker').onchange = () => {
  addFiles($('picker').files);
  $('picker').value = '';
};
$('text').oninput = render;
const openTab = (text) => {
  sendText = text;
  render();
};
$('tab-files').onclick = () => openTab(false);
$('tab-text').onclick = () => openTab(true);
$('change').onclick = () => {
  fromLink = false;
  $('code').value = '';
  render();
  $('code').focus();
};
// The field's own letters are not where the boxes are.
$('code').onclick = () => $('code').setSelectionRange(9, 9);
let codeBefore = '';
$('code').addEventListener('beforeinput', () => { codeBefore = $('code').value; });
$('code').oninput = () => {
  const box = $('code');
  const [text, cursor] = formatCode(codeBefore, box.value, box.selectionStart);
  // The style shows capitals. Rewriting what a phone keyboard is still
  // composing can double letters, so only touch it for the dash.
  if (text !== box.value.toUpperCase()) {
    box.value = text;
    box.setSelectionRange(cursor, cursor);
  }
  render();
};
$('code').onkeydown = (e) => {
  if (e.key === 'Enter') start();
};
$('send').onclick = start;
$('cancel').onclick = () => {
  if (active) {
    active.cancelled = true;
    active.wake();
  }
};
$('again').onclick = () => {
  if (getCode) return receive();
  $('status').hidden = true;
  $('form').hidden = false;
  render();
};
for (const type of ['dragover', 'dragleave', 'drop']) {
  addEventListener(type, (e) => {
    e.preventDefault();
    $('drop').classList.toggle('over', type === 'dragover');
    if (type === 'drop' && !active) {
      sendText = false;
      addFiles(e.dataTransfer.files);
    }
  });
}
addEventListener('beforeunload', (e) => {
  if (active || unsaved) e.preventDefault();
});
addEventListener('hashchange', readLink);
render();
if (window.RTCPeerConnection && window.crypto?.subtle) {
  readLink();
} else {
  show('This browser cannot send files directly. Try a current version of Chrome, Safari, Edge or Firefox.', '', { state: 'bad' });
  $('again').hidden = true;
}
