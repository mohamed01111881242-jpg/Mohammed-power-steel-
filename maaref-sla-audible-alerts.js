(()=>{'use strict';
if(window.MAAREF_SLA_AUDIBLE_ALERTS)return;window.MAAREF_SLA_AUDIBLE_ALERTS=true;
const board=document.getElementById('liveFoodOrdersBoard');if(!board)return;
const key='maaref_admin_sla_alerts_enabled';
let enabled=localStorage.getItem(key)==='1',audioContext=null;
const style=document.createElement('style');
style.textContent='.mrf-sla-alert-control{display:flex;align-items:center;gap:9px;flex-wrap:wrap;margin:10px 0 14px;padding:11px 13px;border:1px solid #f0d69a;border-radius:13px;background:#fffaf0}.mrf-sla-alert-control button{border:0;border-radius:10px;padding:9px 13px;background:#8b5b08;color:#fff;font-weight:700;cursor:pointer}.mrf-sla-alert-control button[aria-pressed=true]{background:#176b4a}.mrf-sla-alert-control span{font-size:12px;color:#6b5a35}.mrf-sla-alert-control .mrf-sla-alert-state{font-weight:700}';
document.head.appendChild(style);
const control=document.createElement('div');control.className='mrf-sla-alert-control';control.innerHTML='<button type="button" id="mrfSlaAlertToggle" aria-pressed="false">تفعيل إنذار التأخير الصوتي</button><span class="mrf-sla-alert-state" id="mrfSlaAlertState" role="status" aria-live="polite"></span><span>ينبه عند تجاوز مهلة تجهيز المطعم أو التوصيل أثناء فتح لوحة الإدارة.</span>';
board.parentElement.insertBefore(control,board);
const button=control.querySelector('#mrfSlaAlertToggle'),state=control.querySelector('#mrfSlaAlertState');
function render(){button.setAttribute('aria-pressed',String(enabled));button.textContent=enabled?'إيقاف إنذار التأخير':'تفعيل إنذار التأخير الصوتي';state.textContent=enabled?'الإنذار مفعل على هذا الجهاز':'الإنذار متوقف';}
function tone(){try{const C=window.AudioContext||window.webkitAudioContext;if(!C)return;audioContext=audioContext||new C();if(audioContext.state==='suspended')audioContext.resume();[0,.28,.56].forEach((delay,i)=>{const osc=audioContext.createOscillator(),gain=audioContext.createGain();osc.type='sine';osc.frequency.value=i===1?660:880;gain.gain.setValueAtTime(.0001,audioContext.currentTime+delay);gain.gain.exponentialRampToValueAtTime(.12,audioContext.currentTime+delay+.025);gain.gain.exponentialRampToValueAtTime(.0001,audioContext.currentTime+delay+.18);osc.connect(gain);gain.connect(audioContext.destination);osc.start(audioContext.currentTime+delay);osc.stop(audioContext.currentTime+delay+.2);});}catch(e){console.warn('SLA alert sound unavailable',e);}}
function alertFor(stage){const card=stage.closest('.mrf-live-order');if(!card)return;const order=card.querySelector('.mrf-live-order-top strong')?.textContent?.trim()||'طلب مطعم';const label=stage.dataset.slaLabel||stage.querySelector('.mrf-sla-meta strong')?.textContent?.trim()||'مرحلة تشغيل';const alertKey='maaref-sla-alert:'+order+'|'+label;if(sessionStorage.getItem(alertKey))return;sessionStorage.setItem(alertKey,'1');tone();if('Notification'in window&&Notification.permission==='granted'){try{const n=new Notification('تنبيه تأخير — معارف',{body:order+' · '+label+' تجاوز المهلة المحددة',tag:alertKey,renotify:false});n.onclick=()=>{window.focus();card.scrollIntoView({behavior:'smooth',block:'center'});n.close();};}catch(e){console.warn('SLA notification unavailable',e);}}}
function scan(){if(!enabled||document.visibilityState!=='visible')return;board.querySelectorAll('.mrf-stage.is-red').forEach(alertFor);}
button.addEventListener('click',async()=>{if(!enabled){if('Notification'in window&&Notification.permission==='default'){try{await Notification.requestPermission();}catch(_){}}enabled=true;localStorage.setItem(key,'1');tone();}else{enabled=false;localStorage.setItem(key,'0');}render();scan();});
new MutationObserver(scan).observe(board,{childList:true,subtree:true,attributes:true,attributeFilter:['class']});
document.addEventListener('visibilitychange',scan);
window.addEventListener('focus',scan);
render();scan();
})();