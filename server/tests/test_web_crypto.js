'use strict';
const assert = require('node:assert/strict');
const path = require('node:path');
const cp = require('node:child_process');
const root = path.resolve(__dirname, '../web');
// Resolve only the explicitly vendored package; no npm install or network at test time.
process.env.NODE_PATH = path.join(root, 'vendor'); require('node:module').Module._initPaths();
globalThis.sodium = require(path.join(root, 'vendor/libsodium-wrappers.js'));
require(path.join(root, 'wordlist.js')); require(path.join(root, 'account-crypto.js'));
(async () => {
  const C = globalThis.HarborCrypto; await C.ready;
  const zero = new Uint8Array(32), known = Array(23).fill('abandon').concat('art').join(' ');
  assert.equal(C.encodeWords(zero), known); assert.deepEqual(C.decodeWords(known), zero);
  assert.throws(() => C.decodeWords(Array(24).fill('abandon').join(' ')));
  assert.throws(() => C.decodeWords('not a recovery phrase'));
  const password = 'Harbor ＡＢＣ 12345 🔐';
  const registration = C.register('  WEB@harbor.invalid ', password), body = registration.body;
  assert.equal(body.email, 'web@harbor.invalid'); assert.equal(registration.words.split(' ').length, 24);
  assert(!JSON.stringify(body).includes(password)); assert.equal(sodium.from_base64(body.wrapped_vk_pw, sodium.base64_variants.URLSAFE_NO_PADDING).length, 72);
  const vk = C.unlock(password, body), hex = sodium.to_hex(vk);
  assert.deepEqual(C.unlock(password.normalize('NFKC'), body), vk);
  assert.throws(() => C.unlock('incorrect passphrase', body));
  assert.equal(C.recoverStart(body.email, registration.words).rc_auth, body.rc_auth);
  const changed = C.changePassword(password, 'Another browser passphrase 456!', body);
  assert.deepEqual(C.unlock('Another browser passphrase 456!', changed), vk);
  assert.throws(() => C.unlock(password, changed));
  const recovered = C.recoverFinish(registration.words, 'Recovered browser passphrase 789!', {recovery_token:'test-token',wrapped_vk_rc:body.wrapped_vk_rc});
  assert.deepEqual(C.unlock('Recovered browser passphrase 789!', recovered), vk);
  const rotated = C.rotateRecovery(password, body);
  assert.notEqual(rotated.body.rc_auth, body.rc_auth); assert.equal(C.recoverStart(body.email, rotated.words).rc_auth, rotated.body.rc_auth);
  assert.throws(() => C.login(body.email,password,{salt:body.kdf.salt,ops:1,mem:1024}));
  if (process.argv[2]) {
    const helper = process.argv[2];
    const verify = fixture => {
      const r = cp.spawnSync(helper, [], {input:JSON.stringify(fixture),encoding:'utf8'});
      assert.equal(r.status,0,r.stderr);
    };
    verify({body,password:password.normalize('NFKC'),words:registration.words,vk:hex});
    verify({body:{...body,...changed},password:'Another browser passphrase 456!',words:registration.words,vk:hex});
    verify({body:{...body,...recovered},password:'Recovered browser passphrase 789!',words:registration.words,vk:hex});
    verify({body:{...body,...rotated.body},password:password.normalize('NFKC'),words:rotated.words,vk:hex});
    const r = cp.spawnSync(helper,['generate'],{encoding:'utf8'}); assert.equal(r.status,0,r.stderr);
    const native = JSON.parse(r.stdout);
    assert.equal(sodium.to_hex(C.unlock(native.password,native.body)),native.vk);
    assert.equal(C.login(native.body.email,native.password,native.body.kdf).auth_key,native.body.auth_key);
    assert.equal(C.recoverStart(native.body.email,native.words).rc_auth,native.body.rc_auth);
    const finish = C.recoverFinish(native.words,'Web recovery of native account',{recovery_token:'native-token',wrapped_vk_rc:native.body.wrapped_vk_rc});
    assert.equal(sodium.to_hex(C.unlock('Web recovery of native account',finish)),native.vk);
  }
  C.wipe(vk);
  console.log('web-crypto: BIP-39, password changes, recovery rotation and native interoperability: PASS');
})().catch(error => { console.error(error); process.exitCode=1; });
