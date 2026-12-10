(()=>{'use strict';
const css=`
#maarefChatLauncher{position:fixed;z-index:9998;bottom:18px;right:18px;border:0;border-radius:999px;background:#176b4b;color:#fff;padding:13px 18px;font-weight:700;box-shadow:0 5px 24px #0003;cursor:pointer}
#maarefChatPanel{position:fixed;z-index:9999;right:16px;bottom:76px;width:min(390px,calc(100vw - 24px));height:min(590px,calc(100vh - 105px));background:#fff;border:1px solid #dce7df;border-radius:16px;box-shadow:0 12px 42px #0003;display:none;overflow:hidden;direction:rtl;color:#17352a;font:14px Arial,sans-serif}
#maarefChatPanel.open{display:flex;flex-direction:column}
#maarefChatPanel *{box-sizing:border-box}
#maarefChatPanel header{background:#176b4b;color:white;padding:12px;display:flex;justify-content:space-between;align-items:center}
#maarefChatPanel button{cursor:pointer}
#maarefChatPanel .mc-body{display:grid;grid-template-columns:115px 1fr;min-height:0;flex:1}
#maarefChatPanel .mc-side{border-left:1px solid #e6eee8;overflow:auto;background:#f8fbf9}
#maarefChatPanel .mc-targets{padding:8px;border-bottom:1px solid #e6eee8}
#maarefChatPanel select{width:100%;padding:7px;border:1px solid #d4e1d8;border-radius:8px;background:#fff;font-size:12px}
#maarefChatPanel .mc-open{width:100%;border:0;background:#e5f2e9;color:#155c40;border-radius:7px;padding:7px;margin-top:6px;font-size:12px}
#maarefChatPanel .mc-thread{padding:8px;border:0;border-bottom:1px solid #e6eee8;background:transparent;width:100%;text-align:right;font-size:12px;color:#20392d}
#maarefChatPanel .mc-thread.active{background:#dcefe3}
#maarefChatPanel .mc-unread{background:#c53c32;color:white;border-radius:20px;padding:1px 5px;font-size:10px}
#maarefChatPanel .mc-chat{display:flex;flex-direction:column;min-width:0;min-height:0}
#maarefChatPanel .mc-chat-title{padding:9px;border-bottom:1px solid #e6eee8;font-weight:700}
#maarefChatPanel .mc-messages{flex:1;overflow:auto;padding:10px;background:#f5f8f6}
#maarefChatPanel .mc-msg{max-width:88%;padding:8px 10px;border-radius:12px;background:white;margin:7px 0;overflow-wrap:anywhere;white-space:pre-wrap;box-shadow:0 1px 2px #0001}
#maarefChatPanel .mc-msg.mine{background:#dff2e5;margin-right:auto}
#maarefChatPanel .mc-msg small{display:block;color:#74847a;font-size:10px;margin-top:4px}
#maarefChatPanel .mc-compose{display:flex;gap:5px;padding:8px;border-top:1px solid #e6eee8}
#maarefChatPanel .mc-compose input{min-width:0;flex:1;border:1px solid #d4e1d8;border-radius:9px;padding:9px}
#maarefChatPanel .mc-compose button{border:0;background:#176b4b;color:white;border-radius:9px;padding:0 12px}
#maarefChatPanel .mc-muted{color:#75867b;padding:12px;text-align:center;font-size:12px}
@media(max-width:500px){#maarefChatPanel{right:8px;bottom:70px;width:calc(100vw - 16px);height:calc(100vh - 92px)}#maarefChatPanel .mc-body{grid-template-columns:105px 1fr}}
`;
const style=document.createElement('style');style.textContent=css;document.head.appendChild(style);
const esc=s=>String(s??'').replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
document.body.insertAdjacentHTML('beforeend',`
<button id="maarefChatLauncher" type="button">💬 المحادثات</button>
<section id="maarefChatPanel" aria-label="محادثات معارف">
<header><strong>💬 محادثات معارف</strong><button id="mcClose" type="button" style="background:transparent;border:0;color:white;font-size:20px">×</button></header>
<div class="mc-body"><aside class="mc-side"><div class="mc-targets"><select id="mcTarget"><option value="">ابدأ محادثة جديدة</option></select><button class="mc-open" id="mcStart" type="button">فتح المحادثة</button></div><div id="mcThreads"></div></aside>
<div class="mc-chat"><div class="mc-chat-title" id="mcTitle">اختر محادثة</div><div class="mc-messages" id="mcMessages"><div class="mc-muted">اختر محادثة من القائمة أو ابدأ واحدة جديدة.</div></div><form class="mc-compose" id="mcForm"><input id="mcText" maxlength="5000" placeholder="اكتب رسالتك..." autocomplete="off"><button type="submit">إرسال</button></form></div></div>
</section>`);
const $=id=>document.getElementById(id),panel=$('maarefChatPanel');
$('maarefChatLauncher').addEventListener('click',()=>{panel.classList.toggle('open');if(panel.classList.contains('open'))refreshAll();});
$('mcClose').addEventListener('click',()=>panel.classList.remove('open'));
let client=null,uid=null,targets=[],threads=[],active=null,busy=false;$('maarefChatLauncher').style.display='none';
function typeName(t){return ({company_courier:'الشركة ↔ المندوب',courier_restaurant:'المندوب ↔ المطعم',customer_courier:'العميل ↔ المندوب',company_restaurant:'الشركة ↔ المطعم',restaurant_customer:'المطعم ↔ العميل',restaurant_platform:'المطعم ↔ معارف',delivery_company_platform:'شركة التوصيل ↔ معارف',worker_organization:'العامل ↔ جهة العمل'})[t]||'محادثة';}
async function refreshTargets(){
 const {data,error}=await client.rpc('list_my_maaref_chat_targets');
 if(error){$('mcTarget').innerHTML='<option>تعذر تحميل جهات المحادثة</option>';return;}
 targets=data||[];
 $('mcTarget').innerHTML='<option value="">ابدأ محادثة جديدة</option>'+targets.map((x,i)=>'<option value="'+i+'">'+esc(typeName(x.conversation_type)+' · '+x.label+(x.service_request_id?' · طلب '+x.service_request_id.slice(0,8):''))+'</option>').join('');
}
async function refreshThreads(){
 const {data,error}=await client.rpc('list_my_maaref_conversations');
 if(error){$('mcThreads').innerHTML='<div class="mc-muted">تعذر تحميل المحادثات: '+esc(error.message)+'</div>';return;}
 threads=data||[];
 $('mcThreads').innerHTML=threads.map(x=>'<button class="mc-thread '+(active===x.conversation_id?'active':'')+'" data-chat="'+x.conversation_id+'"><strong>'+esc(typeName(x.conversation_type))+'</strong><br>'+esc(x.other_party||'محادثة')+(x.service_request_id?'<br><small>طلب '+x.service_request_id.slice(0,8)+'</small>':'')+(Number(x.unread_count)>0?' <span class="mc-unread">'+x.unread_count+'</span>':'')+'</button>').join('')||'<div class="mc-muted">لا توجد محادثات بعد.</div>';
}
async function openChat(id){
 active=id;const c=threads.find(x=>x.conversation_id===id);$('mcTitle').textContent=c?typeName(c.conversation_type)+' · '+(c.other_party||''):'محادثة';
 await loadMessages();await client.rpc('mark_maaref_chat_read',{p_conversation_id:id});await refreshThreads();
}
async function loadMessages(){
 if(!active)return;
 const {data,error}=await client.rpc('list_maaref_chat_messages',{p_conversation_id:active,p_before:null});
 if(error){$('mcMessages').innerHTML='<div class="mc-muted">'+esc(error.message)+'</div>';return;}
 const rows=(data||[]).slice().reverse();
 $('mcMessages').innerHTML=rows.map(m=>'<div class="mc-msg '+(m.sender_user_id===uid?'mine':'')+'">'+esc(m.body)+(m.attachment_url?'<br><a href="'+esc(m.attachment_url)+'" target="_blank" rel="noopener">📎 '+esc(m.attachment_name||'مرفق')+'</a>':'')+'<small>'+new Date(m.created_at).toLocaleString('ar-EG')+'</small></div>').join('')||'<div class="mc-muted">ابدأ المحادثة برسالة.</div>';
 $('mcMessages').scrollTop=$('mcMessages').scrollHeight;
}
$('mcThreads').addEventListener('click',e=>{const b=e.target.closest('[data-chat]');if(b)openChat(b.dataset.chat);});
$('mcStart').addEventListener('click',async()=>{
 const idx=$('mcTarget').value;if(idx==='')return;
 const t=targets[Number(idx)];if(!t)return;
 const {data,error}=await client.rpc('create_maaref_conversation',{p_type:t.conversation_type,p_service_request_id:t.service_request_id||null,p_target_organization_id:t.organization_id||null,p_target_user_id:t.target_user_id||null});
 if(error){alert('تعذر فتح المحادثة: '+error.message);return;}
 await refreshThreads();await openChat(data);
});
$('mcForm').addEventListener('submit',async e=>{
 e.preventDefault();const body=$('mcText').value.trim();if(!active||!body||busy)return;
 busy=true;const {error}=await client.rpc('send_maaref_chat_message',{p_conversation_id:active,p_body:body,p_attachment_url:null,p_attachment_name:null});busy=false;
 if(error){alert('تعذر إرسال الرسالة: '+error.message);return;}
 $('mcText').value='';await loadMessages();await refreshThreads();
});
async function refreshAll(){if(!client||!uid)return;await refreshTargets();await refreshThreads();if(active)await loadMessages();}
async function init(){
 if(typeof db!=='undefined'&&db)client=db;else if(typeof cloud!=='undefined'&&cloud)client=cloud;
 if(!client)return;
 const {data}=await client.auth.getUser();uid=data?.user?.id||null;
 setInterval(()=>{if(panel.classList.contains('open')&&uid){refreshThreads();if(active)loadMessages();}},6000);
 if(!uid){client.auth.onAuthStateChange((_e,session)=>{uid=session?.user?.id||null;$('maarefChatLauncher').style.display=uid?'block':'none';if(uid)refreshAll();});return;}
 $('maarefChatLauncher').style.display='block';await refreshAll();
 client.auth.onAuthStateChange((_e,session)=>{uid=session?.user?.id||null;$('maarefChatLauncher').style.display=uid?'block':'none';if(!uid){panel.classList.remove('open');active=null;}else refreshAll();});
}
if(document.readyState==='loading')document.addEventListener('DOMContentLoaded',init);else init();
})();