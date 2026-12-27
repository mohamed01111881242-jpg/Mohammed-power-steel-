(()=>{'use strict';
const client=typeof db!=='undefined'?db:(window.MAAREF_ADMIN_DB||window.MAAREF_AI_DB||null);
if(!client||!document.body)return;
const css=`
#mn-root{position:fixed;z-index:10020;top:calc(env(safe-area-inset-top, 0px) + 12px);right:12px;left:auto;margin:0;direction:rtl;font-family:Tahoma,Arial,sans-serif;color:#19372a;flex:0 0 auto}
#mn-bell{border:0;border-radius:999px;background:#145c42;color:#fff;padding:9px 13px;box-shadow:0 3px 12px #0002;cursor:pointer;font-weight:700;white-space:nowrap}
#mn-count{display:inline-block;background:#c43b32;color:#fff;border-radius:20px;padding:0 6px;margin-right:5px;font-size:11px}
#mn-panel{display:none;position:absolute;top:48px;left:0;width:min(390px,calc(100vw - 28px));max-height:78vh;overflow:auto;background:#fff;border:1px solid #dce8e0;border-radius:15px;box-shadow:0 12px 35px #0003}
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
.mn-item small{color:#87948b;font-size:10px}\n.mn-item .mn-action{display:inline-block;margin-top:8px;border:0;border-radius:8px;padding:7px 10px;background:#176b4a;color:#fff;font:700 11px Tahoma;cursor:pointer}
#mn-settings{padding:12px;border-top:1px solid #e6eee8;display:grid;gap:10px}
#mn-settings label{display:flex;gap:8px;align-items:center;font-size:12px}
#mn-settings input[type=tel]{width:100%;padding:9px;border:1px solid #d7e3db;border-radius:8px}
#mn-settings button{border:0;border-radius:9px;padding:9px 12px;background:#176b4a;color:#fff;cursor:pointer}
#mn-status{font-size:11px;color:#68786e;min-height:18px}
#mn-toast{position:fixed;z-index:10030;top:66px;left:14px;max-width:min(420px,calc(100vw - 28px));background:#123b2c;color:#fff;border-radius:12px;padding:12px 14px;box-shadow:0 5px 22px #0003;display:none;direction:rtl;font:13px Tahoma,Arial;align-items:center;justify-content:space-between;gap:10px}
#mn-toast.show{display:flex}#mn-toast.critical{background:#8d1d18;border:2px solid #ffd3a3;box-shadow:0 8px 28px #8d1d1855}
#mn-toast button{flex:0 0 auto;border:1px solid #fff9;border-radius:8px;padding:6px 9px;background:#fff;color:#8d1d18;font-weight:700;cursor:pointer;font:12px Tahoma,Arial}
@media(max-width:480px){#mn-bell{padding:8px 11px;font-size:13px}#mn-panel{top:44px;left:0}#mn-toast{top:58px;left:8px}}
`;
const style=document.createElement('style');style.textContent=css;document.head.appendChild(style);
document.body.insertAdjacentHTML('beforeend',`
<div id="mn-root">
 <button id="mn-bell" type="button" aria-label="الإشعارات">🔔 <span class="mn-bell-label">الإشعارات</span> <span id="mn-count" hidden>0</span></button>
 <section id="mn-panel" aria-label="مركز إشعارات معارف">
  <header id="mn-head"><strong>مركز إشعارات معارف</strong><button id="mn-close" type="button" aria-label="إغلاق">×</button></header>
  <div id="mn-tabs"><button type="button" id="mn-refresh">تحديث</button><button type="button" id="mn-enable-push">تفعيل إشعارات الهاتف</button></div>
  <div id="mn-list"><p style="text-align:center;color:#75847a">جارٍ تحميل الإشعارات...</p></div>
  <div id="mn-settings">
   <strong>إعدادات التنبيهات</strong>
   <label><input id="mn-inapp" type="checkbox" checked> تنبيهات منبثقة داخل معارف</label>
   <label><input id="mn-push" type="checkbox"> السماح بإشعارات الهاتف</label>
   <label><input id="mn-wa" type="checkbox"> أوافق على استقبال إشعارات معارف عبر واتساب</label>
   <input id="mn-phone" type="tel" inputmode="tel" placeholder="رقم واتساب بصيغة دولية مثل +2010xxxxxxxx">
   <label><input id="mn-sound" type="checkbox"> صوت التنبيه عند وصول إشعار جديد</label>
   <button type="button" id="mn-test-sound" class="light">اختبار صوت التنبيه</button>
   <button type="button" id="mn-save">حفظ الإعدادات</button>
   <div id="mn-status">إشعارات الخلفية تعتمد على إذن المتصفح وإعدادات الهاتف. التكرار الصوتي داخل التطبيق يعمل أثناء فتح الصفحة فقط. واتساب يحتاج ربط Meta وقالبًا معتمدًا وموافقتك الصريحة.</div>
  </div>
 </section>
</div><div id="mn-toast" role="status" aria-live="polite"></div>`);
const $=id=>document.getElementById(id);

let uid=null,channel=null,rows=[],prefs={in_app_enabled:true,push_enabled:false,whatsapp_enabled:false,whatsapp_phone:null},swReg=null,pushSubscriptionAvailable=false;
const criticalPattern=/(عاجل|تحذير|خطر|تأخير|متأخر|انتهت المهلة|لم يتم الاستلام|مشكلة|طارئ|فشل|إلغاء اضطراري|مطلوب تأكيدك|طلب ركاب جديد|مهمة توصيل جديدة|طلب طعام جديد|وصل طلب دعم جديد)/i;
let alertAudio=null,alertAudioUnlocked=false,criticalAlertInterval=null,criticalAlertTimeout=null;
function stopCriticalAlert(){
 if(criticalAlertInterval){clearInterval(criticalAlertInterval);criticalAlertInterval=null;}
 if(criticalAlertTimeout){clearTimeout(criticalAlertTimeout);criticalAlertTimeout=null;}
}
function unlockAlertAudio(){
 const C=window.AudioContext||window.webkitAudioContext;if(!C)return;
 try{if(!alertAudio)alertAudio=new C();if(alertAudio.state==='suspended')alertAudio.resume();alertAudioUnlocked=true;}catch(_){}
}
['pointerdown','touchstart','keydown'].forEach(type=>document.addEventListener(type,unlockAlertAudio,{once:true,passive:true,capture:true}));
function playAlertSound(critical){
 if(!$('mn-sound').checked)return;
 const C=window.AudioContext||window.webkitAudioContext;if(!C)return;
 try{
  if(!alertAudio)alertAudio=new C();
  if(alertAudio.state==='suspended')alertAudio.resume();
  if(!alertAudioUnlocked&&alertAudio.state!=='running')return;
  const now=alertAudio.currentTime,tones=critical?[1046,784,1046]:[880];
  tones.forEach((hz,i)=>{
   const o=alertAudio.createOscillator(),g=alertAudio.createGain(),start=now+i*.22;
   o.type=critical?'triangle':'sine';o.frequency.value=hz;o.connect(g);g.connect(alertAudio.destination);
   g.gain.setValueAtTime(.0001,start);g.gain.exponentialRampToValueAtTime(critical ? .13 : .075,start+.025);
   g.gain.exponentialRampToValueAtTime(.0001,start+.16);o.start(start);o.stop(start+.18);
  });
  if(critical&&navigator.vibrate)navigator.vibrate([250,120,250,120,400]);
 }catch(_){}
}
function showToast(title,body){
 const critical=criticalPattern.test(String(title||'')+' '+String(body||''));
 stopCriticalAlert();
 playAlertSound(critical);
 const el=$('mn-toast');
 if(prefs.in_app_enabled!==false){
  el.replaceChildren();
  const message=document.createElement('span');
  message.textContent=(critical?'⚠️ تنبيه مهم: ':'')+(title||'إشعار جديد')+(body?' — '+body:'');
  el.appendChild(message);
  if(critical){
   const silence=document.createElement('button');silence.type='button';silence.textContent='إسكات التنبيه';
   silence.addEventListener('click',event=>{event.stopPropagation();stopCriticalAlert();el.classList.remove('show');});
   el.appendChild(silence);
   criticalAlertInterval=setInterval(()=>{if(!document.hidden)playAlertSound(true);},3500);
   criticalAlertTimeout=setTimeout(stopCriticalAlert,30000);
  }
  el.classList.toggle('critical',critical);el.classList.add('show');
  clearTimeout(showToast.timer);showToast.timer=setTimeout(()=>{el.classList.remove('show');stopCriticalAlert();},critical?30000:6500);
 }
}
function render(){
 const unread=rows.filter(x=>!x.read_at).length;$('mn-count').textContent=unread>99?'99+':String(unread);$('mn-count').hidden=!unread;
 $('mn-list').innerHTML=rows.length?rows.map(x=>'<article class="mn-item '+(!x.read_at?'unread':'')+'" data-notification="'+x.id+'"><strong>'+String(x.title||'').replace(/[&<>]/g,'')+'</strong><p>'+String(x.body||'').replace(/[&<>]/g,'')+'</p><small>'+new Date(x.created_at).toLocaleString('ar-EG')+(x.read_at?' · تمت القراءة':' · جديد')+'</small>'+(x.payload?.action_type==='provider_settlement_support'?'<button type="button" class="mn-action" data-notification-action="'+x.id+'">'+String(x.payload.action_label||'التواصل مع الدعم بشأن الدفع').replace(/[&<>]/g,'')+'</button>':'')+'</article>').join(''):'<p style="text-align:center;color:#75847a;padding:18px">لا توجد إشعارات حتى الآن.</p>';
}
async function loadRows(){
 if(!uid)return;
 const {data,error}=await client.from('maaref_notifications').select('id,title,body,target_path,payload,read_at,created_at').eq('user_id',uid).order('created_at',{ascending:false}).limit(30);
 if(error){$('mn-list').textContent='تعذر تحميل الإشعارات: '+error.message;return;}
 rows=data||[];render();
}
async function loadPrefs(){
 if(!uid)return;
 let {data,error}=await client.from('maaref_notification_preferences').select('*').eq('user_id',uid).maybeSingle();
 if(error){$('mn-status').textContent='تعذر تحميل الإعدادات: '+error.message;return;}
 if(!data){const inserted=await client.from('maaref_notification_preferences').upsert({user_id:uid},{onConflict:'user_id'}).select('*').maybeSingle();data=inserted.data;}
 const {data:pushRows,error:pushError}=await client.from('maaref_push_subscriptions').select('endpoint').eq('user_id',uid).limit(1);
 pushSubscriptionAvailable=!pushError&&(pushRows||[]).length>0;
 if(data){
  prefs=data;
  $('mn-inapp').checked=data.in_app_enabled!==false;
  $('mn-push').checked=data.push_enabled===true&&pushSubscriptionAvailable;
  $('mn-wa').checked=data.whatsapp_enabled===true;
  $('mn-phone').value=data.whatsapp_phone||'';
  if(data.push_enabled===true&&!pushSubscriptionAvailable){
   $('mn-status').textContent=pushError?'تعذر التحقق من اشتراك إشعارات الهاتف. حاول تحديث الإعدادات.':'تفضيل الإشعارات محفوظ، لكن لا يوجد جهاز مسجل لاستقبالها. اضغط «تفعيل إشعارات الهاتف» على هذا الجهاز.';
  }
 }
 $('mn-sound').checked=localStorage.getItem('maaref_notification_sound')!=='0';
}
function base64ToBytes(base64){const padding='='.repeat((4-base64.length%4)%4);const raw=atob((base64+padding).replace(/-/g,'+').replace(/_/g,'/'));return Uint8Array.from([...raw].map(c=>c.charCodeAt(0)));}
async function enablePush(){
 const previousPushEnabled=Boolean(prefs?.push_enabled===true&&pushSubscriptionAvailable);
 if(!uid){$('mn-push').checked=false;$('mn-status').textContent='سجّل الدخول أولًا لتفعيل إشعارات الهاتف.';return;}
 if(!('serviceWorker'in navigator)||!('PushManager'in window)||!('Notification'in window)){
  $('mn-push').checked=previousPushEnabled;$('mn-status').textContent='هذا المتصفح لا يدعم إشعارات الويب. جرّب Chrome على الهاتف.';return;
 }
 if(!window.isSecureContext){
  $('mn-push').checked=previousPushEnabled;$('mn-status').textContent='إشعارات الهاتف تحتاج رابط HTTPS.';return;
 }
 try{
  const permission=await Notification.requestPermission();if(permission!=='granted')throw new Error('لم تسمح بإظهار الإشعارات من إعدادات المتصفح.');
  const pushWorkerPath=document.querySelector('meta[name="maaref-push-sw"]')?.content||'./maaref-sw.js';
  swReg=await navigator.serviceWorker.register(pushWorkerPath);
  const {data:cfg,error}=await client.functions.invoke('maaref-notification-dispatcher',{body:{action:'get-config'}});
  if(error||!cfg?.vapid_public_key)throw new Error('مفتاح إشعارات الهاتف لم يُضبط بعد في إعدادات الخادم.');
  let sub=await swReg.pushManager.getSubscription();
  if(!sub)sub=await swReg.pushManager.subscribe({userVisibleOnly:true,applicationServerKey:base64ToBytes(cfg.vapid_public_key)});
  const json=sub.toJSON();
  const {error:saveError}=await client.from('maaref_push_subscriptions').upsert({user_id:uid,endpoint:json.endpoint,p256dh:json.keys?.p256dh,auth_secret:json.keys?.auth,user_agent:navigator.userAgent},{onConflict:'user_id,endpoint'});
  if(saveError)throw saveError;
  const {error:preferenceError}=await client.from('maaref_notification_preferences').upsert({user_id:uid,push_enabled:true,updated_at:new Date().toISOString()},{onConflict:'user_id'});
  if(preferenceError)throw preferenceError;
  pushSubscriptionAvailable=true;prefs={...prefs,push_enabled:true};
  $('mn-push').checked=true;$('mn-status').textContent='تم تفعيل إشعارات الهاتف لهذا الحساب والجهاز. ستصل التنبيهات المدعومة عند ورود أحداث جديدة.';
 }catch(e){
  $('mn-push').checked=previousPushEnabled;
  $('mn-status').textContent='تعذر التفعيل: '+(e?.message||String(e));
 }
}
async function savePrefs(){
 if(!uid)return;
 const wa=$('mn-wa').checked,phone=$('mn-phone').value.trim(),pushEnabled=$('mn-push').checked;
 if(wa&&!/^[+][1-9]\d{7,14}$/.test(phone)){$('mn-status').textContent='اكتب رقم واتساب بصيغة دولية صحيحة، مثل +2010xxxxxxxx.';return;}
 if(pushEnabled){
  const {data:pushRows,error:pushError}=await client.from('maaref_push_subscriptions').select('endpoint').eq('user_id',uid).limit(1);
  if(pushError||!pushRows?.length){
   $('mn-push').checked=false;
   $('mn-status').textContent='لم يتم حفظ تفعيل الإشعارات؛ سجّل هذا الجهاز أولًا بالضغط على «تفعيل إشعارات الهاتف».';
   return;
  }
 }
 const next={user_id:uid,in_app_enabled:$('mn-inapp').checked,push_enabled:pushEnabled,whatsapp_enabled:wa,whatsapp_phone:wa?phone:null,whatsapp_consent_at:wa?new Date().toISOString():null,updated_at:new Date().toISOString()};
 const {error}=await client.from('maaref_notification_preferences').upsert(next,{onConflict:'user_id'});
 if(error){$('mn-status').textContent='تعذر حفظ الإعدادات: '+error.message;return;}
 prefs={...prefs,...next};localStorage.setItem('maaref_notification_sound',$('mn-sound').checked?'1':'0');
 if(!next.push_enabled){
  // Keep device registrations so the account can re-enable push without subscribing again.
  // The server-side preference disables delivery for all devices until the user turns it back on.
  prefs={...prefs,push_enabled:false};
 }
 $('mn-status').textContent='تم حفظ إعداداتك. إعداد إشعارات الهاتف يطبق على الحساب، ويمكن إعادة تفعيله من أي جهاز مسجل. واتساب يظل معطلاً فعليًا حتى اكتمال ربط Meta واعتماد قالب الرسالة.';
}
async function markRead(id){
 stopCriticalAlert();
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
$('mn-bell').addEventListener('click',()=>{$('mn-panel').classList.toggle('open');if($('mn-panel').classList.contains('open')){loadRows();loadPrefs();}});
$('mn-close').addEventListener('click',()=>$('mn-panel').classList.remove('open'));
$('mn-refresh').addEventListener('click',loadRows);$('mn-enable-push').addEventListener('click',enablePush);$('mn-push').addEventListener('change',()=>{if($('mn-push').checked)enablePush();});$('mn-test-sound').addEventListener('click',()=>{unlockAlertAudio();playAlertSound(false);$('mn-status').textContent='تم طلب تشغيل صوت تجريبي. إذا لم تسمعه، ارفع صوت الجهاز واسمح بالصوت للمتصفح.';});$('mn-save').addEventListener('click',savePrefs);
$('mn-list').addEventListener('click',e=>{const action=e.target.closest('[data-notification-action]');const item=e.target.closest('[data-notification]');if(!item)return;const id=action?.dataset.notificationAction||item.dataset.notification,row=rows.find(x=>x.id===id);if(action)e.stopPropagation();markRead(id);if(row?.target_path)location.href=row.target_path;});
client.auth.getSession().then(({data})=>start(data.session?.user)).catch(()=>{});
client.auth.onAuthStateChange((_event,session)=>{setTimeout(()=>start(session?.user),0);});
})();