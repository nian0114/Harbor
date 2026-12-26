#!/usr/bin/env node
// Dependency-free Chrome DevTools Protocol transport for capture.py.
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import readline from 'node:readline';
import {StringDecoder} from 'node:string_decoder';
import {spawn} from 'node:child_process';
import {pathToFileURL} from 'node:url';

const [chromePath, root, mode] = process.argv.slice(2);
const profile = fs.mkdtempSync(path.join(os.tmpdir(), 'hb-chrome-'));
const chrome = spawn(chromePath, [...(mode === 'foreground' ? [] : ['--headless=new']), '--disable-gpu', '--no-first-run',
  '--no-default-browser-check', '--disable-background-networking', '--disable-extensions', '--disable-renderer-backgrounding', '--disable-backgrounding-occluded-windows',
  '--remote-debugging-pipe', `--user-data-dir=${profile}`, 'about:blank'],
  {stdio: ['ignore', 'ignore', 'pipe', 'pipe', 'pipe']});
let sequence = 0, buffer = '', stderr = '', session;
const contexts = new Map();
const pending = new Map();
const decoder = new StringDecoder('utf8');
const emit = value => process.stdout.write(JSON.stringify(value) + '\n');
function rejectPending(error) {
  for (const p of pending.values()) { clearTimeout(p.timer); p.reject(error); }
  pending.clear();
}
chrome.stderr.on('data', d => { stderr = (stderr + d).slice(-2000); });
chrome.on('error', rejectPending);
chrome.on('exit', (code, signal) => rejectPending(Error(`Chrome exited: code=${code} signal=${signal}; ${stderr}`)));
chrome.stdio[3].on('error', rejectPending);
chrome.stdio[4].on('data', d => {
  buffer += decoder.write(d);
  let i;
  while ((i = buffer.indexOf('\0')) >= 0) {
    const message = JSON.parse(buffer.slice(0, i)); buffer = buffer.slice(i + 1);
    if(message.method==='Runtime.executionContextCreated') {
      const context=message.params.context;
      if(context.auxData?.isDefault)contexts.set(context.auxData.frameId,context.id);
    }
    if(message.method==='Runtime.executionContextDestroyed') {
      for(const [frame,id] of contexts)if(id===message.params.executionContextId)contexts.delete(frame);
    }
    if(message.method==='Runtime.executionContextsCleared')contexts.clear();
    const p = pending.get(message.id);
    if (p) { pending.delete(message.id); clearTimeout(p.timer);
      message.error ? p.reject(Error(JSON.stringify(message.error))) : p.resolve(message.result); }
  }
});
function cdp(method, params = {}, sessionId) {
  return new Promise((resolve, reject) => {
    if (chrome.exitCode !== null || chrome.signalCode !== null) {
      reject(Error(`Chrome exited before ${method}: code=${chrome.exitCode} signal=${chrome.signalCode}; ${stderr}`));return;
    }
    const id = ++sequence;
    const timer = setTimeout(() => { pending.delete(id); reject(Error(`${method}: timeout; ${stderr}`)); }, 15000);
    pending.set(id, {resolve, reject, timer});
    chrome.stdio[3].write(JSON.stringify({id, method, params, sessionId}) + '\0');
  });
}
const call = (method, params) => cdp(method, params, session);
async function evaluate(expression, contextId) {
  const result = await call('Runtime.evaluate', {expression, contextId, returnByValue: true, awaitPromise: true});
  if (result.exceptionDetails) throw Error(result.exceptionDetails.exception?.description || result.exceptionDetails.text);
  return result.result?.value;
}
// Only the harness clock/randomness are controlled. All UI states still go
// through prototype.js and existing app actions. Every navigation resets them.
const clockScript = `(() => {
  let time=0, next=0, seed=42; const timers=new Map(), RealDate=Date;
  const epoch=Date.parse('2026-11-17T14:58:00Z');
  window.Date=class extends RealDate { constructor(...a){super(...(a.length?a:[epoch+time]));} static now(){return epoch+time;} };
  Math.random=()=>{seed=(Math.imul(seed,1664525)+1013904223)>>>0;return seed/4294967296;};
  window.setTimeout=(fn,ms=0,...args)=>{const id=++next;timers.set(id,{fn,args,at:time+Math.max(1,ms),interval:0});return id;};
  window.setInterval=(fn,ms=1,...args)=>{const id=++next;timers.set(id,{fn,args,at:time+Math.max(1,ms),interval:Math.max(1,ms)});return id;};
  window.clearTimeout=window.clearInterval=id=>timers.delete(id);
  window.__advance=ms=>{const end=time+ms;let count=0;while(true){let best=null;for(const pair of timers)if(pair[1].at<=end&&(!best||pair[1].at<best[1].at))best=pair;
    if(!best)break;if(++count>10000)throw Error('timer overflow');const[id,t]=best;time=t.at;
    if(t.interval)t.at+=t.interval;else timers.delete(id);if(typeof t.fn==='function')t.fn(...t.args);else (0,eval)(t.fn);
  }time=end;};
})();`;
const recipes = fs.readFileSync(new URL('./prototype.js', import.meta.url), 'utf8');
const findLines = JSON.parse(fs.readFileSync(new URL('./fixtures/find-lines.json', import.meta.url), 'utf8'));
const finishAnimations = `(() => {
  for (const animation of document.getAnimations()) {
    animation.pause();
    const timing = animation.effect.getComputedTiming();
    animation.currentTime = Number.isFinite(timing.endTime) ? timing.endTime : 0;
    if (animation.effect.target?.matches('.toast.out')) animation.currentTime = Math.min(150, timing.activeDuration / 2);
  }
  const style = document.createElement('style');
  style.textContent = '* { caret-color: transparent !important; }';
  document.head.appendChild(style);
})();`;
try {
  const {targetId} = await cdp('Target.createTarget', {url:'about:blank'});
  ({sessionId:session} = await cdp('Target.attachToTarget',{targetId,flatten:true}));
  await call('Page.enable'); await call('Runtime.enable');
  await call('Emulation.setDeviceMetricsOverride', {width:1400,height:900,deviceScaleFactor:1,mobile:false});
  await call('Emulation.setTimezoneOverride', {timezoneId:'Asia/Shanghai'});
  await call('Page.addScriptToEvaluateOnNewDocument',{source:clockScript});
  emit({ready:true});
  for await (const line of readline.createInterface({input:process.stdin, crlfDelay:Infinity})) {
    const request = JSON.parse(line);
    if (request.quit) break;
    let snippetPressed = false;
    let snippetStateEvidence;
    const releaseSnippet = async () => {
      if (!snippetPressed) return;
      await call('Input.dispatchMouseEvent',{type:'mouseMoved',x:0,y:0,buttons:1});
      await call('Input.dispatchMouseEvent',{type:'mouseReleased',x:0,y:0,button:'left',buttons:0,clickCount:1});
      snippetPressed = false;
    };
    try {
      await call('Page.bringToFront');
      await call('Emulation.setEmulatedMedia',{features:[{name:'prefers-reduced-motion',value:[190,191].includes(request.id)?'reduce':'no-preference'}]});
      await call('Page.navigate',{url:pathToFileURL(path.join(root,'prototype/index.html')).href});
      let ready=false;
      for(let i=0;i<100;i++) {
        try {ready=await evaluate("document.readyState==='complete'&&!!window.A");}catch{}
        if(ready)break; await new Promise(r=>setTimeout(r,50));
      }
      if(!ready)throw Error('prototype did not load');
      // A 900px iframe provides the real CSS media-query viewport for SM-80,
      // while the outer screenshot canvas remains exactly 1400x900.
      let frameContext;
      if(request.id===80) {
        const url=pathToFileURL(path.join(root,'prototype/index.html')).href;
        await evaluate(`document.body.innerHTML='<iframe id="captureFrame" style="display:block;border:0;width:900px;height:900px;margin:auto" src="${url}"></iframe>'`);
        let loaded=false;
        for(let i=0;i<100;i++) {
          const {frameTree}=await call('Page.getFrameTree');
          const child=frameTree.childFrames?.[0];
          frameContext=child && contexts.get(child.frame.id);
          if(frameContext) {
            try {loaded=await evaluate("document.readyState==='complete'&&!!window.A",frameContext);}catch{}
          }
          if(loaded)break;await new Promise(r=>setTimeout(r,50));
        }
        if(!loaded)throw Error('narrow prototype iframe did not load');
      }
      if (['mac','linux'].includes(request.mode)) {
        // The demo stage otherwise shrinks the application to96vw by
        // viewport-minus148px. Match the actual native window dimensions;
        // retain the application's own chrome, corners and component CSS.
        await evaluate(`(() => {
          const style=document.createElement('style');
          style.textContent='html,body{margin:0!important;width:100%;height:100%;overflow:hidden!important}.stage{display:block!important;padding:0!important;gap:0!important;min-height:0!important;height:100vh!important}.mode-switch,.stage-hint{display:none!important}#window{width:100vw!important;height:100vh!important;max-width:none!important;max-height:none!important;min-height:0!important;margin:0!important}';
          document.head.appendChild(style);
        })()`,frameContext);
      }
      await evaluate(`(${recipes})({id:${JSON.stringify(request.id)},mode:${JSON.stringify(request.mode)},searchQuery:${JSON.stringify(request.searchQuery ?? null)},hostGroup:${JSON.stringify(request.hostGroup ?? null)},hostSort:${JSON.stringify(request.hostSort ?? null)},snippetState:${JSON.stringify(request.snippetState ?? null)},sessionState:${JSON.stringify(request.sessionState ?? null)},newTabState:${JSON.stringify(request.newTabState ?? null)},appTheme:${JSON.stringify(request.appTheme ?? null)},knownVariant:${JSON.stringify(request.knownVariant ?? null)},hostVariant:${JSON.stringify(request.hostVariant ?? null)},findLines:${JSON.stringify(findLines)},advance:async ms=>{__advance(ms);await new Promise(resolve=>requestAnimationFrame(()=>requestAnimationFrame(resolve)));}})`,frameContext);
      if ([174,175,178,179,180,181].includes(request.id)) {
        const selector = [174,175].includes(request.id) ? '.tab.active' : '.pane';
        const index = [180,181].includes(request.id) ? 1 : 0;
        const point = await evaluate(`(() => {const r=document.querySelectorAll(${JSON.stringify(selector)})[${index}].getBoundingClientRect();return {x:r.x+20,y:r.y+12};})()`,frameContext);
        await call('Input.dispatchMouseEvent',{type:'mouseMoved',...point});
        if(selector === '.pane') {
          await call('DOM.enable');await call('CSS.enable');
          const {root:doc}=await call('DOM.getDocument');const {nodeIds}=await call('DOM.querySelectorAll',{nodeId:doc.nodeId,selector});
          await call('CSS.forcePseudoState',{nodeId:nodeIds[index],forcedPseudoClasses:['hover']});
        }
      } else if (request.id >= 160) await call('Input.dispatchMouseEvent',{type:'mouseMoved',x:0,y:0});
      if (request.openNotifications) await evaluate(`document.querySelector("#bellBtn").click()`,frameContext);
      if (request.inspectFind) {
        await call('Input.dispatchMouseEvent',{type:'mouseMoved',x:0,y:0});
        if (request.blurFind) await evaluate(`document.querySelector('[data-filt="find"]').blur()`,frameContext);
        if (Number.isInteger(request.hoverFind)) {
          const box = await evaluate(`(() => { const r=document.querySelectorAll('.find-bar .icon-btn')[${request.hoverFind}].getBoundingClientRect();return {x:r.x+r.width/2,y:r.y+r.height/2};})()`,frameContext);
          await call('Input.dispatchMouseEvent',{type:'mouseMoved',...box});
        }
      }
      if (request.hostVariant) {
        await call('Input.dispatchMouseEvent',{type:'mouseMoved',x:0,y:0});
        if(['row-hover','action-hover'].includes(request.hostVariant)) {
          const point=await evaluate(`(() => {
            const row=document.querySelector('tr.host-row[data-host-id="h2"]');
            const el=${JSON.stringify(request.hostVariant)}==='action-hover'?row?.querySelector('button'):row;
            if(!el)throw Error('Hosts hover target missing');const r=el.getBoundingClientRect();
            return {x:${JSON.stringify(request.hostVariant)}==='action-hover'?r.x+r.width/2:r.x+80,y:r.y+r.height/2};
          })()`,frameContext);
          await call('Input.dispatchMouseEvent',{type:'mouseMoved',...point});
          await evaluate(`(() => {
            const row=document.querySelector('tr.host-row[data-host-id="h2"]');
            if(!row?.matches(':hover')||(${JSON.stringify(request.hostVariant)}==='action-hover'&&!row.querySelector('button')?.matches(':hover')))
              throw Error('Hosts requested row/button is not hovered');
          })()`,frameContext);
        }
      }
      if (request.appTheme && request.id === 42) {
        await call('Input.dispatchMouseEvent',{type:'mouseMoved',x:0,y:0});
        if (['card-hover','card-active'].includes(request.snippetState)) {
          const point=await evaluate(`(() => {
            const el=[...document.querySelectorAll('.snippet-card')].find(e=>e.querySelector('.sc-title .tag')?.textContent.trim()==='分组: prod');
            if(!el)throw Error('Snippet pointer target missing');const r=el.getBoundingClientRect();
            return {x:r.x+r.width/2,y:r.y+r.height/2};
          })()`,frameContext);
          await call('Input.dispatchMouseEvent',{type:'mouseMoved',...point});
          if(request.snippetState==='card-active') {
            snippetPressed=true;
            await call('Input.dispatchMouseEvent',{type:'mousePressed',...point,button:'left',buttons:1,clickCount:1});
          }
        }
        snippetStateEvidence=await evaluate(`(() => {
          const phase=${JSON.stringify(request.snippetState)}, card=[...document.querySelectorAll('.snippet-card')].find(e=>e.querySelector('.sc-title .tag')?.textContent.trim()==='分组: prod');
          if(phase==='card-active'&&!card?.matches(':active'))throw Error('Snippet card is not actually held');
          if(phase==='card-hover'&&!card?.matches(':hover'))throw Error('Snippet card is not hovered');
          return {app_theme:${JSON.stringify(request.appTheme)},snippet_state:phase,
            pressed:!!card?.matches(':active'),hovered:!!card?.matches(':hover'),
            scope:'Actual DOM/pointer state; visual and physical acceptance remain separate'};
        })()`,frameContext);
      }
      if (request.knownVariant) {
        await call('Input.dispatchMouseEvent',{type:'mouseMoved',x:0,y:0});
        if (['card-hover','row-hover'].includes(request.knownVariant)) {
          const box=await evaluate(`(() => {
            const el=${request.knownVariant === 'card-hover' ? "[...document.querySelectorAll('.known-card')].find(e=>e.textContent.includes('10.88.2.11'))" : "document.querySelector('.known-table tr.rowlink')"};
            if(!el)throw Error('Known hover target is missing');
            const r=el.getBoundingClientRect();return {x:r.x+80,y:r.y+r.height/2};
          })()`,frameContext);
          await call('Input.dispatchMouseEvent',{type:'mouseMoved',...box});
        }
        await evaluate(`(() => {
          const phase=${JSON.stringify(request.knownVariant)}, list=['list','row-hover'].includes(phase);
          if(document.querySelectorAll('.known-card').length!==(list?0:4) ||
              document.querySelectorAll('.known-table tr.rowlink').length!==(list?4:0) ||
              !!document.querySelector('#modalRoot .drawer-rows')!==(phase==='detail'))
            throw Error('Known compound state is incomplete');
          if(phase==='card-hover'&&!document.querySelector('.known-card:hover'))throw Error('Known card is not hovered');
          if(phase==='row-hover'&&!document.querySelector('.known-table tr.rowlink:hover'))throw Error('Known row is not hovered');
        })()`,frameContext);
      }
      if ([156,157].includes(request.id)) {
        const box=await evaluate(`(() => {const c=[...document.querySelectorAll('.known-card')].find(x=>x.textContent.includes('10.88.2.11'));const r=c.getBoundingClientRect();return {x:r.x+80,y:r.y+r.height/2};})()`,frameContext);
        await call('Input.dispatchMouseEvent',{type:'mouseMoved',...box});
      }
      await evaluate('document.fonts.ready',frameContext);
      if (request.id >= 182 && request.id <= 189) {
        await evaluate(`(() => {for(const a of document.getAnimations()){a.pause();const target=a.effect.target;const duration=a.effect.getComputedTiming().endTime;
          a.currentTime=target?.matches('.pane.focus-pulse')?90:target?.matches('.workspace-enter .pane')?100:target?.matches('.view-layer-out,.term-view.view-enter')?80:target?.matches('.connect-progress-fill,.connect-node-end')?1450:Number.isFinite(duration)?duration:450;}})()`,frameContext);
      } else await evaluate(finishAnimations,frameContext);
      const {data}=await call('Page.captureScreenshot',{format:'png',captureBeyondViewport:false});
      fs.writeFileSync(request.output,Buffer.from(data,'base64'));
      const find = request.inspectFind ? await evaluate(`(() => {
        const root=document.querySelector('.find-bar');
        const describe=el=>{const c=getComputedStyle(el),r=el.getBoundingClientRect();return {frame:[r.x,r.y,r.width,r.height],font:c.fontFamily,size:c.fontSize,lineHeight:c.lineHeight,color:c.color,background:c.backgroundColor,border:c.borderColor,radius:c.borderRadius,padding:c.padding,gap:c.gap,focused:el===document.activeElement};};
        return {bar:describe(root),input:describe(root.querySelector('input')),count:describe(root.querySelector('.f-count')),countText:root.querySelector('.f-count').textContent,buttons:[...root.querySelectorAll('button')].map(describe)};
      })()`,frameContext) : undefined;
      const connection = request.inspectConnection ? await evaluate(`(() => {
        const root=document.querySelector('.connect-wrap');
        const describe=el=>{if(!el)return null;const c=getComputedStyle(el),r=el.getBoundingClientRect();return {frame:[r.x,r.y,r.width,r.height],font:c.fontFamily,size:c.fontSize,lineHeight:c.lineHeight,color:c.color,background:c.backgroundColor,radius:c.borderRadius,padding:c.padding,margin:c.margin,gap:c.gap,overflowY:c.overflowY};};
        return {wrap:describe(root),header:describe(root.querySelector('.connect-head')),title:describe(root.querySelector('.connect-head .h-name')),subtitle:describe(root.querySelector('.connect-head .h-sub')),tile:describe(root.querySelector('.connect-head .os-ico')),track:describe(root.querySelector('.progress-track')),nodes:[...root.querySelectorAll('.node')].map(describe),bars:[...root.querySelectorAll('.bar')].map(describe),log:describe(root.querySelector('.connect-log')),actions:describe(root.lastElementChild)};
      })()`,frameContext) : undefined;
      const sftp = request.inspectSftp ? await evaluate(`(() => {
        const describe=el=>{const c=getComputedStyle(el),r=el.getBoundingClientRect();return {text:el.textContent.trim().slice(0,180),frame:[r.x,r.y,r.width,r.height],font:c.fontFamily,size:c.fontSize,weight:c.fontWeight,lineHeight:c.lineHeight,color:c.color,background:c.backgroundColor,radius:c.borderRadius,padding:c.padding,gap:c.gap,borderTop:c.borderTopWidth,borderRight:c.borderRightWidth};};
        const selectors=['.sftp-pick-search','.sftp-pick-count','.sftp-pick-cols','.sftp-target','.sftp-target-ico','.sftp-target-name','.sftp-target-sub','.sftp-pick-hint','.sftp-head','.select-host-list','.select-host-item','.select-host-item .os-ico','.select-host-item .h-name','.select-host-item .h-sub','.connect-head','.connect-head .h-name','.connect-head .h-sub','.connect-log','.crumbs','.crumb','.navbtn','.filetable th','#xferBar','.xfer-head','.xfer','.x-name','.x-dir','.x-pct','.x-track','.modal','.modal .field label','.modal input'];
        return Object.fromEntries(selectors.map(key=>[key,[...document.querySelectorAll(key)].map(describe)]));
      })()`,frameContext) : undefined;
      const watch = request.inspectWatch ? await evaluate(`(() => {
        const describe=el=>{const c=getComputedStyle(el),r=el.getBoundingClientRect();return {text:el.textContent.trim(),frame:[r.x,r.y,r.width,r.height],size:c.fontSize,weight:c.fontWeight,color:c.color,background:c.backgroundColor};};
        return Object.fromEntries(['.modal','.check-row','.cr-sub','#notifPanel','.n-title','.n-body','.n-ico'].map(key=>[key,[...document.querySelectorAll(key)].map(describe)]));
      })()`,frameContext) : undefined;
      const known = request.inspectKnown ? await evaluate(`(() => {
        const describe=e=>{const c=getComputedStyle(e),r=e.getBoundingClientRect();return {text:e.textContent.trim(),frame:[r.x,r.y,r.width,r.height],fontSize:c.fontSize,fontWeight:c.fontWeight,color:c.color,background:c.backgroundColor,gap:c.gap,padding:c.padding,margin:c.margin};};
        return Object.fromEntries(['.known-toolbar','.known-scroll','.known-title','.known-card','.known-name','.known-ico','.known-search','.known-table tr','.known-table th','.known-table td','.known-scroll .empty','.known-scroll .e-ico','.modal','.modal input','.dr-row'].map(s=>[s,[...document.querySelectorAll(s)].map(describe)]));
      })()`,frameContext) : undefined;
      const workspace = request.id >= 160 ? await evaluate(`(() => {
        const describe=e=>{const c=getComputedStyle(e),r=e.getBoundingClientRect();return {text:e.textContent.trim().slice(0,120),frame:[r.x,r.y,r.width,r.height],font:c.fontSize,color:c.color,background:c.backgroundColor,opacity:c.opacity,visibility:c.visibility,animation:c.animationName};};
        return Object.fromEntries(['.newtab-view','.newtab-search','.newtab-action','.newtab-host','.newtab-empty','.tab','.tab-actions','.tab-action','#tabMode','.term-toolbar','.assist','.pane','.pane-head .tbtn','.connect-panel','.connect-progress','.connect-node','.connect-log','.view-layer-out'].map(s=>[s,[...document.querySelectorAll(s)].map(describe)]));
      })()`,frameContext) : undefined;
      const viewport = ['mac','linux'].includes(request.mode) ? await evaluate(`(() => {
        const r=document.querySelector('#window').getBoundingClientRect();
        if(r.x!==0||r.y!==0||r.width!==innerWidth||r.height!==innerHeight)throw Error('Prototype application does not fill its capture viewport: '+JSON.stringify([r.x,r.y,r.width,r.height,innerWidth,innerHeight]));
        return {canvas:[1400,900],applicationFrame:[r.x,r.y,r.width,r.height],applicationViewport:[innerWidth,innerHeight],normalizedDesktop:true};
      })()`,frameContext) : undefined;
      await releaseSnippet();
      if(snippetStateEvidence) await evaluate(`(() => {if(document.querySelector('#toastStack .toast'))throw Error('Snippet hold cancellation activated an action');})()`,frameContext);
      emit({ok:true,mode:request.mode,...(request.hostVariant ? {capture_state_checks:{app_theme:request.appTheme,host_variant:request.hostVariant,scope:'DOM, query and pointer state; visual acceptance remains pending'}} : {}),...(snippetStateEvidence ? {capture_state_checks:snippetStateEvidence} : {}),...(request.knownVariant ? {capture_state_checks:{app_theme:request.appTheme,known_variant:request.knownVariant,scope:'DOM, theme and pointer state checked; visual acceptance remains separate'}} : {}),clock:'fixed date, seeded random, stepped timers',...(viewport ? {viewport} : {}),...(find ? {find} : {}),...(connection ? {connection} : {}),...(sftp ? {sftp} : {}),...(watch ? {watch} : {}),...(known ? {known} : {}),...(workspace ? {workspace} : {})});
    } catch(error) {await releaseSnippet().catch(()=>{});emit({ok:false,error:String(error.stack || error)});}
  }
} catch(error) {emit({ready:false,error:String(error.stack || error)});process.exitCode=1;}
finally {
  chrome.kill('SIGTERM');
  await new Promise(resolve=>{if(chrome.exitCode!==null||chrome.signalCode!==null)resolve();else{
    chrome.once('exit',resolve);setTimeout(()=>{chrome.kill('SIGKILL');resolve();},2000).unref();}});
  fs.rmSync(profile,{recursive:true,force:true});
}
