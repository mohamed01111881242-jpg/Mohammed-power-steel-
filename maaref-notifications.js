(()=>{'use strict';
const client=(typeof db!=='undefined'&&db)||(typeof cloud!=='undefined'&&cloud)||window.MAAREF_ADMIN_DB||window.MAAREF_AI_DB||null;
if(!client||!document.body)return;
const css=`
#mn-root{position:relative;z-index:10020;top:auto;left:auto;margin-inline-start:0;align-self:center;direction:rtl;font-family:Tahoma,Arial,sans-serif;color:#19372a;flex:0 0 auto}
#mn-bell{border:0;border-radius:999px;background:#145c42;color:#fff;padding:9px 13px;box-shadow:0 3px 12px #0002;cursor:pointer;font-weight:700;white-space:nowrap}
#mn-count{display:inline-block;background:#c43b32;color:#fff;border-radius:20px;padding:0 6px;margin-right:5px;font-size:11px}
#mn-panel{display:none;position:absolute;top:calc(100% + 8px);right:0;left:auto;width:min(390px,calc(100vw - 28px));max-height:78vh;overflow:auto;background:#fff;border:1px solid #dce8e0;border-radius:15px;box-shadow:0 12px 35px #0003;z-index:10030}
#mn-panel.open{display:block}
#mn-head{background:#145c42;color:#fff;padding:12px;display:flex;align-items:center;justify-content:space-between}
#mn-head button{background:transparent;color:#fff;border:0;font-size:20px;cursor:pointer}
#mn-tabs{display:flex;gap:7px;padding:10px;border-bottom:1px solid #e6eee8}
#mn-tabs button{border:0;border-radius:8px;padding:7px 10px;background:#eaf3ed;color:#17583e;cursor:pointer}
#mn-list{padding:9px;display:grid;gap:8px}
.mn-item{border:1px solid #e1eae4;border-radius:10px;padding:10px;cursor:pointer;background:#fff}
.mn-item.unread{border-right:4px solid #176b4a;background:#f5faf6}
.mn-item strong{display:block;font-size:13px}
.mn-item p{margin:4px 0;color:#53645a;font-size:12px}
.mn-item small{color:#87948b;font-size:10px}
#mn-settings{padding:12px;border-top:1px solid #e6eee8;display:grid;gap:10px}
#mn-settings label{display:flex;gap:8px;align-items:center;font-size:12px}
#mn-settings input[type=tel]{width:100%;padding:9px;border:1px solid #d7e3db;border-radius:8px}
#mn-settings button{border:0;border-radius:9px;padding:9px 12px;background:#176b4a;color:#fff;cursor:pointer}
#mn-status{font-size:11px;color:#68786e;min-height:18px}
#mn-toast{position:fixed;z-index:10030;top:66px;left:14px;max-width:min(360px,calc(100vw - 28px));background:#123b2c;color:#fff;border-radius:12px;padding:12px 14px;box-shadow:0 5px 22px #0003;display:none;direction:rtl;font:13px Tahoma,Arial}
#mn-toast.show{display:block}
@media(max-width:480px){#mn-bell{padding:8px 11px;font-size:13px}#mn-panel{top:calc(100% + 8px);right:0;left:auto;width:min(390px,calc(100vw - 20px))}#mn-toast{top:58px;left:8px}}
`;
const style=document.createElement('style');style.textContent=css;document.head.appendChild(style);
document.body.insertAdjacentHTML('beforeend',`
<div id="mn-root">
 <button id="mn-bell" type="button" aria-label="الإشعارات">🔔 <span class="mn-bell-label">الإشعارات</span> <span id="mn-count" hidden>0</span></button>
 <section id="mn-panel" aria-label="مركز إشعارات معارف">
  <header id="mn-head"><strong>مركز إشعارات معارف</strong><button id="mn-close" type="button" aria-label="إغلاق">×</button></header>
  <div id="mn-tabs"><button type="button" id="mn-refresh">تحديث</button><button type="button" id="mn-enable-push">تفعيل إشعارات الهاتف</button><button type="button" id="mn-stop-sound">إيقاف الصوت</button></div>
  <div id="mn-list"><p style="text-align:center;color:#75847a">جارٍ تحميل الإشعارات...</p></div>
  <div id="mn-settings">
   <strong>إعدادات التنبيهات</strong>
   <label><input id="mn-inapp" type="checkbox" checked> تنبيهات منبثقة داخل معارف</label>
   <label><input id="mn-push" type="checkbox" checked> السماح بإشعارات الهاتف</label>
   <label><input id="mn-wa" type="checkbox"> أوافق على استقبال إشعارات معارف عبر واتساب</label>
   <input id="mn-phone" type="tel" inputmode="tel" placeholder="رقم واتساب بصيغة دولية مثل +2010xxxxxxxx">
   <label><input id="mn-sound" type="checkbox" checked> تنبيه صوتي متكرر عند وصول إشعار جديد</label>
   <button type="button" id="mn-save">حفظ الإعدادات</button>
   <div id="mn-status">واتساب لا يعمل إلا بعد ربط Meta واعتماد قالب الرسالة وموافقتك الصريحة.</div>
  </div>
 </section>
</div><div id="mn-toast" role="status" aria-live="polite"></div>`);
const $=id=>document.getElementById(id);
const notificationHost=document.querySelector('[data-notification-host]')||document.querySelector('.header .headrow')||document.querySelector('.top-actions')||document.querySelector('header.top')||document.querySelector('.top');if(notificationHost)notificationHost.appendChild(document.getElementById('mn-root'));
let uid=null,channel=null,rows=[],prefs={in_app_enabled:true,push_enabled:true,whatsapp_enabled:false,whatsapp_phone:null},swReg=null,alarmTimer=null,audioContext=null;
async function unlockNotificationAudio(){try{const C=window.AudioContext||window.webkitAudioContext;if(!C)return;audioContext=audioContext||new C();if(audioContext.state==='suspended')await audioContext.resume();}catch(_){}}
function playNotificationTone(){try{if(!audioContext||audioContext.state!=='running')return;const now=audioContext.currentTime;const oscillator=audioContext.createOscillator(),gain=audioContext.createGain();oscillator.type='sine';oscillator.frequency.setValueAtTime(880,now);oscillator.frequency.setValueAtTime(660,now+.13);gain.gain.setValueAtTime(.0001,now);gain.gain.exponentialRampToValueAtTime(.075,now+.025);gain.gain.exponentialRampToValueAtTime(.0001,now+.32);oscillator.connect(gain);gain.connect(audioContext.destination);oscillator.start(now);oscillator.stop(now+.34);}catch(_){}}
function startNotificationAlarm(){if(!$('mn-sound').checked||alarmTimer)return;playNotificationTone();alarmTimer=setInterval(playNotificationTone,1400);}
function stopNotificationAlarm(){if(alarmTimer){clearInterval(alarmTimer);alarmTimer=null;}}
document.addEventListener('pointerdown',()=>{unlockNotificationAudio();},{once:true,passive:true});
function showToast(title,body){
 if(prefs.in_app_enabled!==false){
  const el=$('mn-toast');el.textContent=(title||'إشعار جديد')+(body?' — '+body:'');el.classList.add('show');
  clearTimeout(showToast.timer);showToast.timer=setTimeout(()=>el.classList.remove('show'),6500);
 }
 if($('mn-sound').checked||localStorage.getItem('maaref_notification_sound')!=='0')startNotificationAlarm();
}
function render(){
 const unread=rows.filter(x=>!x.read_at).length;$('mn-count').textContent=unread>99?'99+':String(unread);$('mn-count').hidden=!unread;
 $('mn-list').innerHTML=rows.length?rows.map(x=>'<article class="mn-item '+(!x.read_at?'unread':'')+'" data-notification="'+x.id+'"><strong>'+String(x.title||'').replace(/[&<>]/g,'')+'</strong><p>'+String(x.body||'').replace(/[&<>]/g,'')+'</p><small>'+new Date(x.created_at).toLocaleString('ar-EG')+(x.read_at?' · تمت القراءة':' · جديد')+'</small></article>').join(''):'<p style="text-align:center;color:#75847a;padding:18px">لا توجد إشعارات حتى الآن.</p>';
}
async function loadRows(){
 if(!uid)return;
 const {data,error}=await client.from('maaref_notifications').select('id,title,body,target_path,read_at,created_at').eq('user_id',uid).order('created_at',{ascending:false}).limit(30);
 if(error){$('mn-list').textContent='تعذر تحميل الإشعارات: '+error.message;return;}
 rows=data||[];render();
}
async function loadPrefs(){
 if(!uid)return;
 let {data,error}=await client.from('maaref_notification_preferences').select('*').eq('user_id',uid).maybeSingle();
 if(error){$('mn-status').textContent='تعذر تحميل الإعدادات: '+error.message;return;}
 if(!data){const inserted=await client.from('maaref_notification_preferences').upsert({user_id:uid},{onConflict:'user_id'}).select('*').maybeSingle();data=inserted.data;}
 if(data){prefs=data;$('mn-inapp').checked=data.in_app_enabled!==false;$('mn-push').checked=data.push_enabled!==false;$('mn-wa').checked=data.whatsapp_enabled===true;$('mn-phone').value=data.whatsapp_phone||'';}
 $('mn-sound').checked=localStorage.getItem('maaref_notification_sound')!=='0';
}
function base64ToBytes(base64){const padding='='.repeat((4-base64.length%4)%4);const raw=atob((base64+padding).replace(/-/g,'+').replace(/_/g,'/'));return Uint8Array.from([...raw].map(c=>c.charCodeAt(0)));}
async function enablePush(){
 if(!('serviceWorker'in navigator)||!('PushManager'in window)||!('Notification'in window)){$('mn-status').textContent='هذا المتصفح لا يدعم إشعارات الويب. جرّب Chrome على الهاتف.';return;}
 if(!window.isSecureContext){$('mn-status').textContent='إشعارات الهاتف تحتاج رابط HTTPS.';return;}
 try{
  const permission=await Notification.requestPermission();if(permission!=='granted')throw new Error('لم تسمح بإظهار الإشعارات من إعدادات المتصفح.');
  swReg=await navigator.serviceWorker.register('./sw.js', { scope: './' });
  const {data:cfg,error}=await client.functions.invoke('maaref-notification-dispatcher',{body:{action:'get-config'}});
  if(error||!cfg?.vapid_public_key)throw new Error('مفتاح إشعارات الهاتف لم يُضبط بعد في إعدادات الخادم.');
  let sub=await swReg.pushManager.getSubscription();
  if(!sub)sub=await swReg.pushManager.subscribe({userVisibleOnly:true,applicationServerKey:base64ToBytes(cfg.vapid_public_key)});
  const json=sub.toJSON();
  const {error:saveError}=await client.from('maaref_push_subscriptions').upsert({user_id:uid,endpoint:json.endpoint,p256dh:json.keys?.p256dh,auth_secret:json.keys?.auth,user_agent:navigator.userAgent},{onConflict:'user_id,endpoint'});
  if(saveError)throw saveError;
  $('mn-push').checked=true;$('mn-status').textContent='تم تفعيل اشتراك هذا الجهاز في إشعارات الهاتف.';
 }catch(e){$('mn-status').textContent='تعذر التفعيل: '+(e?.message||String(e));}
}
async function savePrefs(){
 if(!uid)return;
 const wa=$('mn-wa').checked,phone=$('mn-phone').value.trim();
 if(wa&&!/^[+][1-9]\d{7,14}$/.test(phone)){$('mn-status').textContent='اكتب رقم واتساب بصيغة دولية صحيحة، مثل +2010xxxxxxxx.';return;}
 const next={user_id:uid,in_app_enabled:$('mn-inapp').checked,push_enabled:$('mn-push').checked,whatsapp_enabled:wa,whatsapp_phone:wa?phone:null,whatsapp_consent_at:wa?new Date().toISOString():null,updated_at:new Date().toISOString()};
 const {error}=await client.from('maaref_notification_preferences').upsert(next,{onConflict:'user_id'});
 if(error){$('mn-status').textContent='تعذر حفظ الإعدادات: '+error.message;return;}
 prefs={...prefs,...next};localStorage.setItem('maaref_notification_sound',$('mn-sound').checked?'1':'0');
 if(!next.push_enabled){
  const {data:subs}=await client.from('maaref_push_subscriptions').select('endpoint').eq('user_id',uid);
  for(const x of subs||[]){try{const reg=await navigator.serviceWorker.getRegistration('./');const sub=await reg?.pushManager.getSubscription();if(sub?.endpoint===x.endpoint)await sub.unsubscribe();}catch(_){}}
  await client.from('maaref_push_subscriptions').delete().eq('user_id',uid);
 }
 $('mn-status').textContent='تم حفظ إعداداتك. واتساب يظل معطلاً فعليًا حتى اكتمال ربط Meta واعتماد قالب الرسالة.';
}
async function markRead(id){
 stopNotificationAlarm();
 await client.rpc('mark_maaref_notification_read',{p_notification_id:id});
 const row=rows.find(x=>x.id===id);if(row&&!row.read_at)row.read_at=new Date().toISOString();render();
}
function subscribe(){
 if(channel)client.removeChannel(channel);
 channel=client.channel('maaref-user-notifications-'+uid).on('postgres_changes',{event:'INSERT',schema:'public',table:'maaref_notifications',filter:'user_id=eq.'+uid},payload=>{
  const n=payload.new;if(!rows.some(x=>x.id===n.id)){rows.unshift(n);rows=rows.slice(0,30);render();showToast(n.title,n.body);}
 }).subscribe();
}
async function start(user){
 uid=user?.id||null;
 if(!uid){if(channel)client.removeChannel(channel);channel=null;rows=[];$('mn-root').style.display='none';return;}
 $('mn-root').style.display='block';await Promise.all([loadPrefs(),loadRows()]);subscribe();
}
$('mn-bell').addEventListener('click',()=>{const open=$('mn-panel').classList.toggle('open');$('mn-bell').setAttribute('aria-expanded',String(open));if(open){loadRows();loadPrefs();}});
$('mn-close').addEventListener('click',()=>{$('mn-panel').classList.remove('open');$('mn-bell').setAttribute('aria-expanded','false');});
$('mn-refresh').addEventListener('click',loadRows);$('mn-enable-push').addEventListener('click',enablePush);$('mn-save').addEventListener('click',savePrefs);$('mn-stop-sound').addEventListener('click',stopNotificationAlarm);$('mn-sound').addEventListener('change',()=>{localStorage.setItem('maaref_notification_sound',$('mn-sound').checked?'1':'0');if(!$('mn-sound').checked)stopNotificationAlarm();});
$('mn-list').addEventListener('click',e=>{
 const item=e.target.closest('[data-notification]');if(!item)return;
 const id=item.dataset.notification,row=rows.find(x=>x.id===id);markRead(id);
 if(!row?.target_path)return;
 let destination;try{destination=new URL(row.target_path,location.href);}catch(_){showToast('تعذر فتح الإشعار','رابط الإشعار غير صالح.');return;}
 if(destination.origin!==location.origin){showToast('تعذر فتح الإشعار','تم منع فتح رابط خارجي غير موثوق.');return;}
 if(document.body.dataset.maarefApp==='owner-admin'){
  const allowed=['admin.html','index.html','bus-admin.html','bus-routes-admin.html','city-admin.html','ai-workforce.html'];
  const page=destination.pathname.split('/').pop();
  if(!allowed.includes(page)){showToast('إشعار خارج لوحة الإدارة','تم منع الانتقال إلى تطبيق آخر للحفاظ على جلسة الإدارة.');return;}
 }
 location.href=destination.href;
 });
client.auth.getSession().then(({data})=>start(data.session?.user)).catch(()=>{});
client.auth.onAuthStateChange((_event,session)=>{setTimeout(()=>start(session?.user),0);});
})();