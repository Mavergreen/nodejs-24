'use strict';
// usage: node tests/fixtures/trust-case-verdict.js CHAIN.pem
//   Prints node's verdict on CHAIN (a server's chain, leaf first, for trust-case.test) under node's
//   default trust: "verified", "HOSTNAME" when the chain verifies but the leaf does not name
//   trust-case.test, or the OpenSSL verify error code node reports (UNABLE_TO_VERIFY_LEAF_SIGNATURE,
//   CERT_REJECTED, ...). Exit 0 with a verdict; 3 when node no longer has the internal this reads;
//   4 when the client never took the Certificate message.
//   No private key is needed: a loopback server writes a plaintext TLS 1.2 ServerHello and Certificate
//   carrying CHAIN, then stalls. The client verifies the chain as it takes the Certificate message,
//   the same X509_verify_cert through node's own SecureContext as a real connection, and its verify
//   result is read then, while the handshake waits for a ServerKeyExchange that never comes.
// spec: shipyard QUEUE 286 ruling (A') -- revisit when node gains a public verify-chain API, or the
//       internal (tlsSocket._handle.verifyError) goes away; until then a missing internal fails, never skips.
const net = require('net');
const tls = require('tls');
const fs = require('fs');
const crypto = require('crypto');

// DIAGNOSTIC (nodejs-24#38, temporary): what the client got before a stall, printed only on exit 4.
const t0 = process.hrtime.bigint();
const ms = () => Number((process.hrtime.bigint() - t0) / 1000000n);
const seen = [];
// After the client's error event every note is printed at once: a crash must not lose them.
let live = false;
const note = (s) => { const l = `+${ms()}ms ${s}`; if (live) console.error(`trust-case-verdict: diag: ${l}`); else seen.push(l); };
const stall = setTimeout(() => {
  console.error('trust-case-verdict: the client never took the Certificate message');
  for (const s of seen) console.error(`trust-case-verdict: diag: ${s}`);
  process.exit(4);
}, 15000);

const pems = fs.readFileSync(process.argv[2], 'latin1')
  .match(/-----BEGIN CERTIFICATE-----[\s\S]+?-----END CERTIFICATE-----/g) || [];
// spec: ca-certs CONSUMER.md, row 064 -- a block may carry bytes after its certificate. TLS sends each
//       certificate at its own DER length (OpenSSL refuses a length mismatch before verifying), so the
//       certificate is the block's leading DER SEQUENCE, as OpenSSL's PEM reader takes it.
const derOf = (pem) => {
  const b = Buffer.from(pem.replace(/-----[A-Z ]+-----/g, '').replace(/\s+/g, ''), 'base64');
  const l = b[1];
  if (b[0] !== 0x30 || l === 0x80 || l > 0x84) throw new Error('trust-case-verdict: a block is no DER certificate');
  const n = l < 0x80 ? 2 : 2 + (l & 0x7f);
  const len = l < 0x80 ? l : [...b.subarray(2, n)].reduce((v, x) => v * 256 + x, 0);
  return b.subarray(0, n + len);
};
const ders = pems.map(derOf);
const u24 = (n) => Buffer.from([n >> 16 & 255, n >> 8 & 255, n & 255]);
const handshake = (type, body) => Buffer.concat([Buffer.from([type]), u24(body.length), body]);
const record = (body) => Buffer.concat([Buffer.from([22, 3, 3, body.length >> 8, body.length & 255]), body]);

const server = net.createServer((s) => {
  let got = Buffer.alloc(0);
  s.on('error', () => {});
  s.on('data', (d) => {
    got = Buffer.concat([got, d]);
    if (got.length < 5 || got.length < 5 + got.readUInt16BE(3)) return;
    s.removeAllListeners('data');
    s.on('data', (d) => note(`server got ${d.length} bytes from the client: ${d.toString('hex').slice(0, 64)}`
      + (d[0] === 21 ? ` (alert record: level ${d[5]}, description ${d[6]})` : '')));
    s.on('end', () => note('server: client sent FIN'));
    s.on('close', () => note('server: socket closed'));
    const hello = got.subarray(9); // past the record header (5) and the handshake header (4)
    const sid = hello.subarray(35, 35 + hello[34]);
    const serverHello = Buffer.concat([
      Buffer.from([3, 3]), crypto.randomBytes(32), Buffer.from([sid.length]), sid,
      // ECDHE-ECDSA-AES128-GCM-SHA256, no compression; extensions: renegotiation_info, extended_master_secret
      Buffer.from([0xc0, 0x2b, 0, 0, 9, 0xff, 0x01, 0, 1, 0, 0, 0x17, 0, 0]),
    ]);
    const certs = Buffer.concat(ders.map((d) => Buffer.concat([u24(d.length), d])));
    s.write(Buffer.concat([
      record(handshake(2, serverHello)),
      record(handshake(11, Buffer.concat([u24(certs.length), certs]))),
    ]));
  });
});

server.listen(0, '127.0.0.1', () => {
  const c = tls.connect({
    host: '127.0.0.1', port: server.address().port, servername: 'trust-case.test',
    // TLS 1.3 would encrypt the Certificate message, which this server cannot do.
    maxVersion: 'TLSv1.2', ciphers: 'ECDHE-ECDSA-AES128-GCM-SHA256',
    // node reads the verify result itself, below; rejecting here would free the handle first.
    rejectUnauthorized: false,
  });
  // Never touch c._handle once the handshake failed: verifyError() then segfaults in
  // SSL_CIPHER_get_auth_nid (no current cipher), as the first diagnostic run showed.
  const state = (w) => note(`${w}: authorized=${c.authorized} authorizationError=${c.authorizationError}`
    + ` destroyed=${c.destroyed}`);
  c.on('error', (e) => {
    for (const s of seen) console.error(`trust-case-verdict: diag: ${s}`);
    seen.length = 0; live = true;
    note(`client error: code=${e.code} reason=${e.reason} library=${e.library} function=${e.function}`
      + ` message=${JSON.stringify(e.message)} stack=${JSON.stringify(e.opensslErrorStack)}`);
    state('at error');
  });
  c.on('close', (hadError) => { note(`client close (hadError=${hadError})`); state('at close'); });
  const poll = setInterval(() => {
    const peer = c.getPeerCertificate();
    if (!peer || !peer.raw) return;
    clearInterval(poll);
    clearTimeout(stall);
    if (!c._handle || typeof c._handle.verifyError !== 'function') {
      console.error('trust-case-verdict: tlsSocket._handle.verifyError is gone: move to node\'s public API');
      process.exit(3);
    }
    const e = c._handle.verifyError();
    let verdict = e === null ? 'verified' : String(e.code);
    if (e === null && tls.checkServerIdentity('trust-case.test', peer) !== undefined) verdict = 'HOSTNAME';
    console.log(verdict);
    process.exit(0);
  }, 10);
});
