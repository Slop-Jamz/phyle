# Phyle signaling relay (optional)

**You do not need this.** Code pairing works without it; deploy it only
if you would rather use your own server than public ones.

The tiny server that makes **room-code pairing** work across different
networks. It introduces two peers (SDP + ICE over WebSocket), then steps
aside. **File bytes never touch it** — they go peer-to-peer over the
DTLS-encrypted WebRTC data channel.

Nearby (same Wi-Fi) transfers don't need this at all; they signal
directly over the LAN.

## Deploy it free (Cloudflare Workers)

You need a free Cloudflare account. From this `relay/` folder:

```sh
npx wrangler login     # opens a browser, approve once
npx wrangler deploy
```

Wrangler prints your URL, something like:

```
https://phyle-signaling.<your-subdomain>.workers.dev
```

Then build the app for both devices with that address (note `wss://`, no
trailing slash):

```sh
flutter build windows --dart-define=PHYLE_RELAY=wss://phyle-signaling.<your-subdomain>.workers.dev
```

Sanity check in a browser: visiting the `https://` version of the URL
should say "Phyle signaling relay."

## Cost / limits

Cloudflare's free tier covers this comfortably for personal use:
Workers free tier is 100k requests/day, and a room is one Durable
Object that lives only for the introduction (seconds). If Phyle ever
outgrows that, the relay is ~100 lines and ports anywhere WebSockets
run.

## What the relay can and cannot see

- **Can see:** room codes, IP addresses, connection timing, and the
  SDP/ICE introduction metadata (which includes peer IP candidates).
- **Cannot see:** file names, file contents, or anything after the
  introduction. That traffic is direct peer-to-peer and encrypted by
  the WebRTC protocol itself.

Room codes are 4 letters + 4 digits (~3.3 billion combinations) and a room
only exists while the receiver's Receive screen is open. Someone
guessing a live code would still have to get the receiver to tap
**Accept** before any file moves.
