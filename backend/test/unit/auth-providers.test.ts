import test from 'node:test';
import assert from 'node:assert/strict';
import { ResendEmailOtpProvider, GoogleOAuthProvider } from '../../src/auth/providers.js';

const originalFetch = globalThis.fetch;

test('Resend email OTP provider sends code only to Resend over server-side fetch', async () => {
  let body: any;
  let headers: HeadersInit | undefined;
  globalThis.fetch = async (_input, init) => {
    body = JSON.parse(String(init?.body)); headers = init?.headers;
    return new Response(JSON.stringify({ id: 'email-test-id' }), { status: 200 });
  };
  try {
    await new ResendEmailOtpProvider('server-only-key', 'auth@demandly.example').sendOtp('person@example.com', '482913');
    assert.equal(body.to[0], 'person@example.com');
    assert.match(body.text, /482913/);
    assert.equal((headers as Record<string,string>).authorization, 'Bearer server-only-key');
  } finally { globalThis.fetch = originalFetch; }
});

test('Google provider performs server-side code exchange and verifies email', async () => {
  let calls = 0;
  globalThis.fetch = async (input) => {
    calls++;
    if (String(input).includes('/token')) return new Response(JSON.stringify({ access_token: 'opaque-access-token' }), { status: 200 });
    return new Response(JSON.stringify({ sub: 'google-sub', email: 'person@example.com', email_verified: true, name: 'Person' }), { status: 200 });
  };
  try {
    const identity = await new GoogleOAuthProvider('client-id', 'server-secret').exchangeCode('authorization-code', 'https://app.example.com/callback');
    assert.deepEqual(identity, { subject: 'google-sub', email: 'person@example.com', name: 'Person' });
    assert.equal(calls, 2);
  } finally { globalThis.fetch = originalFetch; }
});

test('Google provider rejects unverified email identities', async () => {
  globalThis.fetch = async (input) => String(input).includes('/token')
    ? new Response(JSON.stringify({ access_token: 'opaque-access-token' }), { status: 200 })
    : new Response(JSON.stringify({ sub: 'google-sub', email: 'person@example.com', email_verified: false }), { status: 200 });
  try {
    await assert.rejects(() => new GoogleOAuthProvider('client-id', 'server-secret').exchangeCode('authorization-code', 'https://app.example.com/callback'));
  } finally { globalThis.fetch = originalFetch; }
});
