import test from 'node:test';
import assert from 'node:assert/strict';
import { createReportEmailProvider, normalizeReportEmails } from '../../src/adapters/report-email.js';

test('normalizes email addresses and removes duplicates', () => {
  assert.deepEqual(normalizeReportEmails(['Admin@Example.com','admin@example.com','reports@example.com']), ['admin@example.com','reports@example.com']);
});
test('rejects invalid email addresses', () => {
  assert.deepEqual(normalizeReportEmails(['invalid','missing-domain@','']), []);
});
test('missing Resend credentials return no provider', () => {
  assert.equal(createReportEmailProvider({provider:'resend',resendApiKey:'',resendFrom:'onboarding@resend.dev',smtpHost:'smtp.gmail.com',smtpPort:587,smtpUser:'user@example.com',smtpPass:'test-pass',emailFrom:'from@example.com'}), null);
});
test('valid Resend configuration creates the email provider', () => {
  const provider = createReportEmailProvider({provider:'resend',resendApiKey:'test-key-not-real',resendFrom:'onboarding@resend.dev',smtpHost:'smtp.gmail.com',smtpPort:587,smtpUser:'user@example.com',smtpPass:'test-pass',emailFrom:'from@example.com'});
  assert.ok(provider); assert.equal(provider.name,'resend');
});
