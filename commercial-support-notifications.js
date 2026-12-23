(()=>{'use strict';
const db=window.MAAREF_ADMIN_DB;if(!db)return;
const $=id=>document.getElementById(id),esc=v=>String(v??'').replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
let authenticated=false;
async function load(){
 if(!authenticated)return;
 const host=$('commercialSupportNotifications');if(!host)return;
 const {data,error}=await db.rpc('commercial_support_my_notifications');
 if(error){host.textContent='تعذر تحميل إشعارات الدعم: '+error.message;return;}
 const items=data?.items||[];
 $('supportUnreadCount').textContent=String(data?.unread_count??0);
 host.innerHTML=items.map(n=>'<article class="case"><div class="case-main"><strong>'+esc(n.title)+'</strong><p class="muted">'+esc(n.body)+' · '+new Date(n.created_at).toLocaleString('ar-EG')+'</p></div><div class="actions"><button class="soft" data-support-read="'+n.id+'" data-case="'+n.case_id+'">'+(n.is_read?'فتح التذكرة':'قراءة وفتح')+'</button></div></article>').join('')||'<div class="empty">لا توجد إشعارات دعم.</div>';
}
document.addEventListener('click',async e=>{const b=e.target.closest('[data-support-read]');if(!b)return;const {error}=await db.rpc('commercial_support_mark_notification_read',{p_notification_id:b.dataset.supportRead});if(error){alert(error.message);return;}if(b.dataset.case){const open=document.querySelector('[data-open="'+b.dataset.case+'"]');if(open)open.click();}await load();});
document.getElementById('refresh')?.addEventListener('click',()=>load());
db.auth.onAuthStateChange((event,session)=>{
 authenticated=!!session;
 if(authenticated)load();
 else{
  const host=$('commercialSupportNotifications');if(host)host.innerHTML='<div class="empty">سجّل الدخول لعرض إشعارات الدعم.</div>';
  const count=$('supportUnreadCount');if(count)count.textContent='0';
 }
});
db.auth.getSession().then(({data})=>{authenticated=!!data?.session;if(authenticated)load();});
setInterval(()=>{if(authenticated&&document.visibilityState==='visible')load();},60000);
})();