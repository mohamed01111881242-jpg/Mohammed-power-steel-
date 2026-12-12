(()=>{'use strict';
if(!('serviceWorker' in navigator))return;
const standalone=()=>window.matchMedia('(display-mode: standalone)').matches||window.navigator.standalone===true;
let deferredPrompt=null;
const css='#maaref-install-app{position:fixed;z-index:10040;right:16px;bottom:18px;border:0;border-radius:999px;padding:12px 17px;background:#d9b66b;color:#173b2b;font:700 13px Tahoma,Arial,sans-serif;box-shadow:0 6px 22px #0003;cursor:pointer}#maaref-install-app:focus-visible{outline:3px solid #176b4a;outline-offset:3px}#maaref-install-hint{position:fixed;z-index:10041;right:16px;bottom:72px;max-width:min(330px,calc(100vw - 32px));padding:12px 15px;border-radius:13px;background:#123b2c;color:#fff;font:13px/1.8 Tahoma,Arial,sans-serif;box-shadow:0 6px 22px #0003;display:none}#maaref-install-hint.show{display:block}@media(max-width:760px){#maaref-install-app{bottom:calc(78px + env(safe-area-inset-bottom));right:10px;padding:10px 14px;font-size:12px}}';
const style=document.createElement('style');style.textContent=css;document.head.appendChild(style);
const button=document.createElement('button');button.id='maaref-install-app';button.type='button';button.textContent='📲 تثبيت تطبيق معارف';button.setAttribute('aria-label','تثبيت تطبيق معارف على الهاتف');
const hint=document.createElement('div');hint.id='maaref-install-hint';hint.setAttribute('role','status');hint.setAttribute('aria-live','polite');
document.body.append(button,hint);
function message(text){hint.textContent=text;hint.classList.add('show');clearTimeout(message.timer);message.timer=setTimeout(()=>hint.classList.remove('show'),8500);}
function update(){if(standalone()){button.hidden=true;hint.classList.remove('show');}else button.hidden=false;}
window.addEventListener('beforeinstallprompt',event=>{event.preventDefault();deferredPrompt=event;button.textContent='📲 تثبيت تطبيق معارف';});
button.addEventListener('click',async()=>{
 if(standalone()){message('تطبيق معارف مثبت بالفعل على جهازك.');return;}
 if(deferredPrompt){deferredPrompt.prompt();const choice=await deferredPrompt.userChoice;deferredPrompt=null;if(choice?.outcome==='accepted'){button.hidden=true;message('تم قبول تثبيت معارف. أكمل خطوة الإضافة إذا ظهرت على هاتفك.');}else message('لم يتم التثبيت. يمكنك المحاولة مرة أخرى لاحقًا.');return;}
 const ua=navigator.userAgent||'';
 if(/iPhone|iPad|iPod/i.test(ua))message('لتثبيت معارف على iPhone: افتح زر المشاركة في Safari ثم اختر «إضافة إلى الشاشة الرئيسية».');
 else if(/Android/i.test(ua))message('إذا لم يظهر طلب التثبيت، افتح قائمة Chrome ⋮ ثم اختر «تثبيت التطبيق» أو «إضافة إلى الشاشة الرئيسية».');
 else message('افتح معارف من Chrome أو Edge على الهاتف، ثم اختر «تثبيت التطبيق» من قائمة المتصفح.');
});
window.addEventListener('appinstalled',()=>{deferredPrompt=null;button.hidden=true;message('تم تثبيت تطبيق معارف بنجاح.');});
window.matchMedia('(display-mode: standalone)').addEventListener?.('change',update);
update();
navigator.serviceWorker.register('./maaref-sw.js',{scope:'./'}).then(reg=>{reg.update().catch(()=>{});}).catch(err=>console.warn('Maaref service worker registration failed',err));
})();