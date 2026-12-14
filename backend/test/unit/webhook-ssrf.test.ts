import test from 'node:test';
import assert from 'node:assert/strict';
import {
  isPublicWebhookAddress,
  parseWebhookUrl,
  resolvePublicWebhookTarget,
  postWebhookSafely,
} from '../../src/webhook-ssrf.js';

test('blocks IPv4 private, loopback, link-local, shared, documentation and metadata ranges', () => {
  for (const ip of [
    '0.0.0.0', '10.1.2.3', '100.64.0.1', '127.0.0.1', '169.254.1.1',
    '169.254.169.254', '172.16.0.1', '172.31.255.254', '192.0.2.1',
    '192.168.1.1', '198.18.0.1', '198.51.100.2', '203.0.113.9', '168.63.129.16', '224.0.0.1', '255.255.255.255',
  ]) assert.equal(isPublicWebhookAddress(ip), false, ip);
  for (const ip of ['1.1.1.1', '8.8.8.8', '93.184.216.34']) assert.equal(isPublicWebhookAddress(ip), true, ip);
});

test('blocks IPv6 unspecified, loopback, ULA, link-local, multicast, mapped-private and special ranges', () => {
  for (const ip of [
    '::', '::1', 'fc00::1', 'fd12:3456::1', 'fe80::1', 'ff02::1',
    '::ffff:127.0.0.1', '::ffff:169.254.169.254', '2001:db8::1', '2001:2::1', '2001:100::1', '2002:0808:0808::1', '3fff::1',
  ]) assert.equal(isPublicWebhookAddress(ip), false, ip);
  assert.equal(isPublicWebhookAddress('2606:4700:4700::1111'), true);
});

test('requires HTTPS and rejects credentials and fragments', () => {
  assert.equal(parseWebhookUrl('https://hooks.example.com/path').protocol, 'https:');
  for (const url of [
    'http://hooks.example.com', 'https://user:pass@hooks.example.com',
    'https://hooks.example.com/#fragment', 'file:///etc/passwd', 'not a url',
  ]) assert.throws(() => parseWebhookUrl(url));
});

test('rejects a hostname when any DNS answer is non-public (mixed A/AAAA included)', async () => {
  await assert.rejects(() => resolvePublicWebhookTarget('https://hooks.example.com', async () => [
    { address: '93.184.216.34', family: 4 }, { address: '10.0.0.8', family: 4 },
  ]), /non-public/);
  await assert.rejects(() => resolvePublicWebhookTarget('https://metadata.example.com', async () => [
    { address: '169.254.169.254', family: 4 },
  ]), /non-public/);
});

test('accepts only public DNS answers and supports public IP literals', async () => {
  const result = await resolvePublicWebhookTarget('https://hooks.example.com', async host => {
    assert.equal(host, 'hooks.example.com');
    return [{ address: '93.184.216.34', family: 4 }];
  });
  assert.equal(result.addresses[0].address, '93.184.216.34');
  const literal = await resolvePublicWebhookTarget('https://1.1.1.1');
  assert.equal(literal.addresses[0].address, '1.1.1.1');
});

test('fails closed on DNS errors and empty answers', async () => {
  await assert.rejects(() => resolvePublicWebhookTarget('https://missing.example', async () => { throw new Error('NXDOMAIN'); }), /DNS resolution failed/);
  await assert.rejects(() => resolvePublicWebhookTarget('https://empty.example', async () => []), /non-public/);
});

test('delivery re-resolves the stored hostname and fails closed before making a request', async () => {
  let lookups = 0;
  await assert.rejects(() => postWebhookSafely('https://hooks.example.com', '{}', {}, 1000, async () => {
    lookups++;
    return [{ address: '127.0.0.1', family: 4 }];
  }), /non-public/);
  assert.equal(lookups, 1);
});
