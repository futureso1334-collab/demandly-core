import { test } from 'node:test';
import assert from 'node:assert/strict';
import { hashApiKey,isAllowedUpload,privateStoragePath } from '../../src/security-utils.js';
test('API key hash is deterministic and does not equal plaintext',()=>{const a=hashApiKey('dmd_test');assert.deepEqual(a,hashApiKey('dmd_test'));assert.notEqual(a.toString(),'dmd_test');});
test('upload signature checks reject mismatched and oversized content',()=>{assert.equal(isAllowedUpload(Buffer.from('%PDF-1.7'),'application/pdf'),true);assert.equal(isAllowedUpload(Buffer.from('%PDF-1.7'),'image/png'),false);assert.equal(isAllowedUpload(new Uint8Array(5*1024*1024+1),'application/pdf'),false);});
test('private storage paths cannot escape their root',()=>{assert.equal(privateStoragePath('/var/private','exports/a.csv'),'/var/private/exports/a.csv');assert.throws(()=>privateStoragePath('/var/private','../etc/passwd'));});
import { encryptSecret,decryptSecret } from '../../src/security-utils.js';
test('webhook secret encryption authenticates ciphertext',()=>{const prior=process.env.WEBHOOK_ENCRYPTION_KEY;process.env.WEBHOOK_ENCRYPTION_KEY=Buffer.alloc(32,7).toString('base64');try{const sealed=encryptSecret('signing-secret');assert.equal(decryptSecret(sealed),'signing-secret');assert.throws(()=>decryptSecret(sealed.slice(0,-2)+'xx'));}finally{if(prior===undefined)delete process.env.WEBHOOK_ENCRYPTION_KEY;else process.env.WEBHOOK_ENCRYPTION_KEY=prior;}});
