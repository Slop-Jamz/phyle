// Sends files from a web browser to a device running Phyle.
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
  constructor(code) {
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
      ? 'No device is waiting with that code. Codes change after every transfer, so check the Receive screen for the current one.'
      : 'Could not reach the pairing service. Check your internet connection, or try another network.');
    const channel = this.channel = this.pc.createDataChannel('phyle', { ordered: true });
    channel.binaryType = 'arraybuffer';
    channel.bufferedAmountLowThreshold = LOW_WATER;
    channel.onopen = channel.onbufferedamountlow = () => this.wake();
    channel.onclose = () => this.lost();
    channel.onmessage = ({ data }) => {
      if (typeof data !== 'string') return;
      try {
        this.inbox.push(JSON.parse(data));
      } catch {
        return;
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
      for (let i = 0; i < bytes.byteLength; i += peer.chunk) {
        if (peer.cancelled || peer.inbox.length) await peer.until(() => true, 0);
        const part = new Uint8Array(bytes, i, Math.min(peer.chunk, bytes.byteLength - i));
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

// ------------------------------------------------------------------- page

const $ = (id) => document.getElementById(id);
let files = [];
let active = null;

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

/** The chosen files, plus what is in the text box. */
function outgoing() {
  if (!$('text').value.trim()) return [...files];
  const text = new File([$('text').value], 'Text.txt', { type: 'text/plain' });
  text.isText = true;
  return [...files, text];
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
  const items = outgoing();
  $('send').disabled = !items.length || !normalizeCode($('code').value);
  $('send').textContent = `Send ${describe(items)}`.trim();
}

function addFiles(list) {
  for (const file of list) {
    if (!files.some((f) => f.name === file.name && f.size === file.size &&
        f.lastModified === file.lastModified)) files.push(file);
  }
  render();
}

function show(title, detail = '', { fraction = null, state = 'busy' } = {}) {
  $('form').hidden = true;
  $('status').hidden = false;
  if ($('title').textContent !== title) $('title').textContent = title;
  $('title').classList.toggle('bad', state === 'bad');
  $('detail').textContent = detail;
  $('bar').hidden = fraction === null;
  if (fraction !== null) $('bar').value = fraction;
  $('cancel').hidden = $('stay').hidden = state !== 'busy';
  $('again').hidden = state === 'busy';
  $('again').textContent = state === 'done' ? 'Send more' : 'Try again';
}

async function start() {
  const code = normalizeCode($('code').value);
  const sending = outgoing();
  if (active || !code || !sending.length) return;
  const total = sending.reduce((n, f) => n + f.size, 0);
  let screen = null;
  // Phones pause pages when the screen turns off.
  const stayAwake = async () => {
    if (active && document.visibilityState === 'visible') {
      screen = await navigator.wakeLock?.request('screen').catch(() => null);
    }
  };
  show('Connecting…', `Looking for ${code}`);
  try {
    active = new Peer(code);
    const peer = active;
    stayAwake();
    document.addEventListener('visibilitychange', stayAwake);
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
    history.replaceState(null, '', location.pathname);
  } catch (e) {
    console.error(e);
    try {
      if (active && !active.gone && active.channel?.readyState === 'open') active.tell({ t: 'cancel' });
    } catch { /* already gone */ }
    show(e instanceof Problem ? e.message : 'Something went wrong. Please try again.',
      active && !active.cancelled
        ? `${e instanceof NoLink ? localNetworkHelp() : ''}Details: ${active.summary()}` : '', { state: 'bad' });
  } finally {
    const peer = active;
    active = null;
    document.removeEventListener('visibilitychange', stayAwake);
    screen?.release().catch(() => {});
    peer?.close();
  }
}

function readLink() {
  const code = normalizeCode(decodeURIComponent(location.hash.slice(1)));
  if (code && !active) {
    $('code').value = code;
    $('hint').textContent = 'Filled in from the link you opened.';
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
$('code').oninput = () => {
  $('hint').textContent = "It's on the Receive screen in Phyle.";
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
  $('status').hidden = true;
  $('form').hidden = false;
  render();
};
for (const type of ['dragover', 'dragleave', 'drop']) {
  addEventListener(type, (e) => {
    e.preventDefault();
    $('drop').classList.toggle('over', type === 'dragover');
    if (type === 'drop' && !active) addFiles(e.dataTransfer.files);
  });
}
addEventListener('beforeunload', (e) => {
  if (active) e.preventDefault();
});
addEventListener('hashchange', readLink);
readLink();
render();
if (!window.RTCPeerConnection || !window.crypto?.subtle) {
  show('This browser cannot send files directly. Try a current version of Chrome, Safari, Edge or Firefox.', '', { state: 'bad' });
  $('again').hidden = true;
}
