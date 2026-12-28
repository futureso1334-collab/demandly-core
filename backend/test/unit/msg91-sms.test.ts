import { test } from 'node:test';
import assert from 'node:assert/strict';
import { Msg91Otp } from '../../src/adapters/sms.js';

const originalFetch = globalThis.fetch;

test('MSG91 send uses authkey, template id, international mobile and fixed 5-minute OTP', async () => {
  let capturedUrl: URL | undefined;
  let capturedInit: RequestInit | undefined;
  globalThis.fetch = async (input, init) => {
    capturedUrl = new URL(String(input));
    capturedInit = init;
    return new Response(JSON.stringify({ type: 'success', request_id: 'provider-request' }), {
      status: 200, headers: { 'content-type': 'application/json' },
    });
  };
  try {
    await new Msg91Otp('auth-secret', 'otp-template').send('+919876543210', '123456');
    assert.equal(capturedUrl?.origin, 'https://control.msg91.com');
    assert.equal(capturedUrl?.pathname, '/api/v5/otp');
    assert.equal(capturedUrl?.searchParams.get('template_id'), 'otp-template');
    assert.equal(capturedUrl?.searchParams.get('mobile'), '919876543210');
    assert.equal(capturedUrl?.searchParams.get('otp'), '123456');
    assert.equal(capturedUrl?.searchParams.get('otp_expiry'), '5');
    assert.equal(capturedUrl?.searchParams.get('otp_length'), '6');
    assert.equal((capturedInit?.headers as Record<string, string>).authkey, 'auth-secret');
    assert.equal(capturedInit?.method, 'POST');
  } finally {
    globalThis.fetch = originalFetch;
  }
});

test('MSG91 verification accepts only provider type success', async () => {
  let capturedUrl: URL | undefined;
  globalThis.fetch = async (input) => {
    capturedUrl = new URL(String(input));
    return new Response(JSON.stringify({ type: 'success', message: 'OTP verified success' }), {
      status: 200, headers: { 'content-type': 'application/json' },
    });
  };
  try {
    assert.equal(await new Msg91Otp('auth-secret', 'otp-template').verify('+919876543210', '123456'), true);
    assert.equal(capturedUrl?.pathname, '/api/v5/otp/verify');
    assert.equal(capturedUrl?.searchParams.get('mobile'), '919876543210');
    assert.equal(capturedUrl?.searchParams.get('otp'), '123456');
  } finally {
    globalThis.fetch = originalFetch;
  }
});

test('MSG91 verification rejects provider type error even on HTTP 200', async () => {
  globalThis.fetch = async () => new Response(JSON.stringify({ type: 'error', message: 'OTP not match' }), {
    status: 200, headers: { 'content-type': 'application/json' },
  });
  try {
    assert.equal(await new Msg91Otp('auth-secret', 'otp-template').verify('+919876543210', '000000'), false);
  } finally {
    globalThis.fetch = originalFetch;
  }
});
