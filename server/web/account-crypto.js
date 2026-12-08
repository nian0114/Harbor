/* Harbor sync protocol v1. All password and recovery operations stay local. */
'use strict';
(() => {
  const S = () => globalThis.sodium;
  const b64 = data => S().to_base64(data, S().base64_variants.URLSAFE_NO_PADDING);
  const decode = value => S().from_base64(value, S().base64_variants.URLSAFE_NO_PADDING);
  const wipe = (...values) => values.forEach(v => { if (v instanceof Uint8Array) S().memzero(v); });
  const email = value => value.trim().replace(/[A-Z]/g, c => c.toLowerCase());
  const device = {name: 'Web browser', platform: 'web'};
  function keys(password, kdf) {
    if (!Number.isSafeInteger(kdf.ops) || kdf.ops < 2 || kdf.ops > 10 || !Number.isSafeInteger(kdf.mem) || kdf.mem < 64 * 1024 * 1024 || kdf.mem > 512 * 1024 * 1024) throw new Error('服务器的密码派生参数不受支持。');
    const salt = decode(kdf.salt);
    if (salt.length !== 16) throw new Error('密码派生参数无效。');
    let mk;
    try {
      mk = S().crypto_pwhash(32, password.normalize('NFKC'), salt, kdf.ops, kdf.mem, S().crypto_pwhash_ALG_ARGON2ID13);
      return {auth: S().crypto_kdf_derive_from_key(32, 1, 'hbauth01', mk), wrap: S().crypto_kdf_derive_from_key(32, 2, 'hbwrap01', mk)};
    } finally { wipe(salt, mk); }
  }
  function recoveryKeys(entropy) {
    return {wrap: S().crypto_kdf_derive_from_key(32, 1, 'hbrcwrap', entropy), auth: S().crypto_kdf_derive_from_key(32, 2, 'hbrcauth', entropy)};
  }
  function seal(key, vk, ad) {
    const nonce = S().randombytes_buf(24);
    const cipher = S().crypto_aead_xchacha20poly1305_ietf_encrypt(vk, S().from_string(ad), null, nonce, key);
    const blob = new Uint8Array(nonce.length + cipher.length); blob.set(nonce); blob.set(cipher, 24);
    try { return b64(blob); } finally { wipe(nonce, cipher, blob); }
  }
  function open(key, wrapped, ad) {
    const blob = decode(wrapped);
    if (blob.length !== 72) { wipe(blob); throw new Error('加密密钥格式无效。'); }
    try { return S().crypto_aead_xchacha20poly1305_ietf_decrypt(null, blob.subarray(24), S().from_string(ad), blob.subarray(0, 24), key); }
    catch { throw new Error('密钥解密失败，请检查密码或恢复码。'); }
    finally { wipe(blob); }
  }
  function encodeWords(entropy) {
    const checksum = S().crypto_hash_sha256(entropy);
    const bits = [...entropy, checksum[0]].map(n => n.toString(2).padStart(8, '0')).join('');
    const words = Array.from({length: 24}, (_, i) => globalThis.HarborWords[parseInt(bits.slice(i * 11, i * 11 + 11), 2)]);
    wipe(checksum); return words.join(' ');
  }
  function decodeWords(value) {
    const words = value.trim().toLowerCase().split(/\s+/);
    if (words.length !== 24) throw new Error('请输入完整的 24 个恢复词。');
    const indices = words.map(w => globalThis.HarborWords.indexOf(w));
    if (indices.some(n => n < 0)) throw new Error('恢复码包含不在词表中的单词。');
    const bits = indices.map(n => n.toString(2).padStart(11, '0')).join('');
    const entropy = Uint8Array.from({length: 32}, (_, i) => parseInt(bits.slice(i * 8, i * 8 + 8), 2));
    const checksum = S().crypto_hash_sha256(entropy);
    const valid = checksum[0] === parseInt(bits.slice(256), 2); wipe(checksum);
    if (!valid) { wipe(entropy); throw new Error('恢复码校验失败，请检查单词和顺序。'); }
    return entropy;
  }
  function passwordFields(vk, password, previous) {
    const kdf = {salt: b64(S().randombytes_buf(16)), ops: Math.max(3, previous?.ops || 3), mem: Math.max(256 * 1024 * 1024, previous?.mem || 0)};
    const k = keys(password, kdf);
    try { return {auth_key: b64(k.auth), kdf, wrapped_vk_pw: seal(k.wrap, vk, 'hb:vk:pw:v1')}; }
    finally { wipe(k.auth, k.wrap); }
  }
  const api = {
    ready: globalThis.sodium.ready,
    encodeWords, decodeWords, wipe,
    register(address, password) {
      const vk = S().randombytes_buf(32), entropy = S().randombytes_buf(32), rc = recoveryKeys(entropy);
      try {
        return {words: encodeWords(entropy), body: {email: email(address), ...passwordFields(vk, password), rc_auth: b64(rc.auth), wrapped_vk_rc: seal(rc.wrap, vk, 'hb:vk:rc:v1'), device}};
      } finally { wipe(vk, entropy, rc.auth, rc.wrap); }
    },
    login(address, password, kdf, totp) {
      const k = keys(password, kdf);
      try { return {email: email(address), auth_key: b64(k.auth), device, ...(totp ? {totp: totp.trim()} : {})}; }
      finally { wipe(k.auth, k.wrap); }
    },
    unlock(password, session) {
      const k = keys(password, session.kdf);
      try { return open(k.wrap, session.wrapped_vk_pw, 'hb:vk:pw:v1'); }
      finally { wipe(k.auth, k.wrap); }
    },
    changePassword(oldPassword, newPassword, session) {
      const k = keys(oldPassword, session.kdf); let vk;
      try { vk = open(k.wrap, session.wrapped_vk_pw, 'hb:vk:pw:v1'); return {auth_key_old: b64(k.auth), ...passwordFields(vk, newPassword, session.kdf)}; }
      finally { wipe(vk, k.auth, k.wrap); }
    },
    rotateRecovery(password, session) {
      const k = keys(password, session.kdf), entropy = S().randombytes_buf(32), rc = recoveryKeys(entropy); let vk;
      try {
        vk = open(k.wrap, session.wrapped_vk_pw, 'hb:vk:pw:v1');
        return {words: encodeWords(entropy), body: {auth_key: b64(k.auth), rc_auth: b64(rc.auth), wrapped_vk_rc: seal(rc.wrap, vk, 'hb:vk:rc:v1')}};
      } finally { wipe(vk, k.auth, k.wrap, entropy, rc.auth, rc.wrap); }
    },
    recoverStart(address, words) {
      const entropy = decodeWords(words), rc = recoveryKeys(entropy);
      try { return {email: email(address), rc_auth: b64(rc.auth)}; }
      finally { wipe(entropy, rc.auth, rc.wrap); }
    },
    recoverFinish(words, password, response) {
      const entropy = decodeWords(words), rc = recoveryKeys(entropy); let vk;
      try {
        vk = open(rc.wrap, response.wrapped_vk_rc, 'hb:vk:rc:v1');
        return {recovery_token: response.recovery_token, ...passwordFields(vk, password, response.kdf), device};
      } finally { wipe(vk, entropy, rc.auth, rc.wrap); }
    }
  };
  globalThis.HarborCrypto = api;
})();
