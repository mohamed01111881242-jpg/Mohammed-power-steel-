(()=>{'use strict';
if(window.MAAREF_RUNTIME_READY)return;window.MAAREF_RUNTIME_READY=true;
const css=`
#maarefOfflineNotice{position:fixed;z-index:20000;inset:auto 12px 12px 12px;margin:auto;width:min(620px,calc(100% - 24px));padding:11px 15px;border-radius:13px;background:#8d271e;color:#fff;box-shadow:0 8px 28px #0003;font:700 13px/1.6 Tahoma,Arial,sans-serif;text-align:center;display:none;direction:rtl}
#maarefOfflineNotice.show{display:block}
:focus-visible{outline:3px solid rgba(215,173,89,.8)!important;outline-offset:3px}
@media(prefers-reduced-motion:reduce){html{scroll-behavior:auto!important}*,*::before,*::after{animation-duration:.01ms!important;animation-iteration-count:1!important;transition-duration:.01ms!important}}
`;
const style=document.createElement('style');style.textContent=css;document.head.appendChild(style);
const notice=document.createElement('div');notice.id='maarefOfflineNotice';notice.setAttribute('role','status');notice.setAttribute('aria-live','polite');notice.textContent='الاتصال بالإنترنت انقطع. لا تغلق الصفحة قبل التأكد من حفظ أي طلب أو تعديل.';document.body.appendChild(notice);
const update=()=>notice.classList.toggle('show',!navigator.onLine);
window.addEventListener('online',update);window.addEventListener('offline',update);update();
const optimizeImages=root=>(root||document).querySelectorAll('img').forEach(img=>{if(!img.hasAttribute('loading')&&img.getBoundingClientRect().top>window.innerHeight*1.2)img.loading='lazy';if(!img.hasAttribute('decoding'))img.decoding='async';});
optimizeImages();
if('MutationObserver'in window){let queued=false;new MutationObserver(records=>{if(queued)return;queued=true;requestAnimationFrame(()=>{queued=false;records.forEach(r=>r.addedNodes.forEach(n=>{if(n.nodeType===1){if(n.matches?.('img')){if(!n.hasAttribute('loading'))n.loading='lazy';n.decoding='async';}optimizeImages(n);}}));});}).observe(document.body,{childList:true,subtree:true});}
document.querySelectorAll('a[target="_blank"]').forEach(a=>{const rel=new Set((a.rel||'').split(/\s+/).filter(Boolean));rel.add('noopener');rel.add('noreferrer');a.rel=[...rel].join(' ');});
})();