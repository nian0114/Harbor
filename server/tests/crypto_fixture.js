'use strict';
const fs=require('node:fs'),path=require('node:path');
const root=path.resolve(__dirname,'../web');process.env.NODE_PATH=path.join(root,'vendor');require('node:module').Module._initPaths();
globalThis.sodium=require(path.join(root,'vendor/libsodium-wrappers.js'));require(path.join(root,'wordlist.js'));require(path.join(root,'account-crypto.js'));
(async()=>{const C=globalThis.HarborCrypto;await C.ready;const a=JSON.parse(fs.readFileSync(0,'utf8'));let result;
 switch(a.op){
 case 'register':result=C.register(a.email,a.password);break;
 case 'login':result=C.login(a.email,a.password,a.kdf,a.code);break;
 case 'password':result=C.changePassword(a.old,a.next,a.session);break;
 case 'rotate':result=C.rotateRecovery(a.password,a.session);break;
 case 'recover_start':result=C.recoverStart(a.email,a.words);break;
 case 'recover_finish':result=C.recoverFinish(a.words,a.password,a.response);break;
 default:throw Error('unknown test operation');}
 process.stdout.write(JSON.stringify(result));
})().catch(e=>{console.error(e.message);process.exitCode=1;});
