import test from 'node:test';
import assert from 'node:assert/strict';
import {
  createReportEmailProvider,
  normalizeReportEmails,
} from '../../src/adapters/report-email.js';

test('normalizes email addresses and removes duplicates', () => {
  assert.deepEqual(
    normalizeReportEmails([
      'Admin@Example.com',
      'admin@example.com',
      'reports@example.com',
    ]),
    ['admin@example.com', 'reports@example.com'],
  );
});

test('rejects invalid email addresses', () => {
  assert.deepEqual(
    normalizeReportEmails([
      'invalid',
      'missing-domain@',
      '',
    ]),
    [],
  );
});

test('missing Resend credentials return NOT_CONFIGURED provider state', () => {
  assert.equal(
    createReportEmailProvider({
      provider: 'resend',
      resendApiKey: '',
      resendFrom: 'onboarding@resend.dev',
    }),
    null,
  );
});

test('valid Resend configuration creates the email provider', () => {
  const provider = createReportEmailProvider({
    provider: 'resend',
    resendApiKey: 'test-key-not-real',
    resendFrom: 'onboarding@resend.dev',
  });

  assert.ok(provider);
  assert.equal(provider.name, 'resend');
});
