(()=>{'use strict';
if(window.MAAREF_DASHBOARD_TOOLS)return;window.MAAREF_DASHBOARD_TOOLS=true;
const path=location.pathname.toLowerCase();
const role=path.includes('restaurant')?'restaurant':path.includes('supervisor')?'supervisor':path.includes('support')?'support':path.includes('admin')?'admin':'other';
if(role==='other')return;
const css=document.createElement('style');
css.textContent=`
.maaref-dash-tools{display:flex;align-items:center;gap:8px;flex-wrap:wrap;padding:11px 13px;margin:12px 0 15px;background:#fff;border:1px solid #dfe8e2;border-radius:14px;box-shadow:0 5px 18px #10251f08;direction:rtl}
.maaref-dash-tools .mrf-search-wrap{display:flex;align-items:center;gap:7px;flex:1 1 230px;min-width:170px}
.maaref-dash-tools input{width:100%;min-width:0;border:1px solid #d9e4dd;border-radius:10px;padding:10px 12px;background:#fbfdfb;color:#17251f;font:13px Tahoma,Arial,sans-serif}
.maaref-dash-tools button{border:1px solid #d8e5dc;border-radius:10px;padding:9px 12px;background:#edf5ef;color:#176b4a;font:700 12px Tahoma,Arial,sans-serif;cursor:pointer;white-space:nowrap}
.maaref-dash-tools button.primary{background:#176b4a;color:#fff;border-color:#176b4a}
.maaref-dash-tools .mrf-tool-status{font-size:11px;color:#728078;min-width:75px}
.maaref-dash-tools [hidden]{display:none!important}
@media(max-width:560px){.maaref-dash-tools{gap:6px;padding:9px}.maaref-dash-tools .mrf-search-wrap{flex-basis:100%}.maaref-dash-tools button{flex:1 1 auto;padding:9px 7px}.maaref-dash-tools .mrf-tool-status{flex-basis:100%}}
`;
document.head.appendChild(css);
const bar=document.createElement('section');bar.className='maaref-dash-tools';bar.setAttribute('aria-label','أدوات لوحة التحكم');bar.innerHTML=`
<label class="mrf-search-wrap"><span aria-hidden="true">⌕</span><input type="search" id="mrfDashboardSearch" autocomplete="off" placeholder="ابحث داخل العناصر الظاهرة..." aria-label="بحث داخل لوحة التحكم"></label>
<button type="button" class="primary" id="mrfDashboardRefresh">↻ تحديث البيانات</button>
<button type="button" id="mrfDashboardExport">⇩ تصدير الظاهر CSV</button>
<button type="button" id="mrfDashboardTop">↑ أعلى الصفحة</button>
<span class="mrf-tool-status" id="mrfDashboardStatus" role="status" aria-live="polite">أدوات سريعة</span>`;
let mount=null;
if(role==='restaurant')mount=document.querySelector('.main .wrap');
else if(role==='support')mount=document.querySelector('#workspace');
else if(role==='supervisor')mount=document.querySelector('#appPanel');
else if(role==='admin')mount=document.querySelector('#cloudOrgBox');
if(!mount)return;
if(role==='restaurant'||role==='supervisor'){const hero=mount.querySelector('.hero');if(hero)hero.insertAdjacentElement('afterend',bar);else mount.prepend(bar);}\nelse if(role==='support'){const stats=mount.querySelector('.stats');if(stats)stats.insertAdjacentElement('afterend',bar);else mount.prepend(bar);}
else mount.insertAdjacentElement('afterend',bar);
if(role==='admin')bar.hidden=mount.classList.contains('hidden');
const selectors={
 restaurant:['#ordersList > .order','#recentOrders > .order','#menuList > .menu-item'],
 support:['#cases > .case','#teamAgents > .case','#qualityMetrics > .case'],
 supervisor:['#moduleCards > .module','#moduleView .card','#moduleView .item','#moduleView .case'],
 admin:['#liveFoodOrdersBoard > *','#adminFoodOrderList > *','#adminCourierSupportTickets > *','#unifiedSupportCases > .case','#marketplaceProductModerationList > *','#marketPromotionModerationList > *','#adminNotificationHistory > *','#ambassadorList > *']
};
const getRows=()=>{const out=[];for(const sel of selectors[role]||[]){document.querySelectorAll(sel).forEach(el=>{if(!out.includes(el)&&!el.classList.contains('empty'))out.push(el);});}return out;};
const search=bar.querySelector('#mrfDashboardSearch'),status=bar.querySelector('#mrfDashboardStatus');
const applySearch=()=>{const q=search.value.trim().toLocaleLowerCase('ar');const rows=getRows();let shown=0;rows.forEach(el=>{const match=!q||el.innerText.toLocaleLowerCase('ar').includes(q);el.hidden=!match;if(match)shown++;});status.textContent=q?(shown+' نتيجة ظاهرة'):(rows.length+' عنصر متاح');};
search.addEventListener('input',applySearch);
const visible=el=>!!(el&&el.getClientRects().length&&!el.disabled);
const clickFirst=arr=>{for(const sel of arr){const el=document.querySelector(sel);if(visible(el)){el.click();return true;}}return false;};
bar.querySelector('#mrfDashboardRefresh').addEventListener('click',()=>{
 let ok=false;
 if(role==='restaurant')ok=clickFirst(['#refreshOrders','#refreshDashboard','#refreshMetrics']);
 if(role==='support')ok=clickFirst(['#refresh','#refreshQuality']);
 if(role==='supervisor')ok=clickFirst(['[data-module-refresh]','#refreshBtn']);
 if(role==='admin'){
  const active=document.querySelector('.page.active')?.id||'home';
  const map={home:['#dashboardRefreshBtn','#refreshLiveFoodOrders'],advancedAnalytics:['#advancedAnalyticsRefresh'],foodOrders:['#adminFoodOrderRefresh','#refreshLiveFoodOrders'],restaurants:['#reloadSectorTools'],couriers:['#adminCourierRefresh'],support:['#unifiedSupportRefresh'],users:['#refreshAdminUsers'],notifications:['#adminNotificationHistoryRefresh'],ambassadors:['#ambassadorRefresh']};
  ok=clickFirst(map[active]||['#dashboardRefreshBtn']);
 }
 status.textContent=ok?'تم طلب تحديث البيانات':'لا يوجد زر تحديث متاح في الصفحة الحالية';
});
bar.querySelector('#mrfDashboardExport').addEventListener('click',()=>{
 const rows=getRows().filter(el=>!el.hidden&&visible(el));
 if(!rows.length){status.textContent='لا توجد عناصر ظاهرة للتصدير';return;}
 const safeCsv=v=>{let s=String(v??'').replace(/\s+/g,' ').trim();if(/^[=+\-@\t\r]/.test(s))s="'"+s;return '"'+s.replace(/"/g,'""')+'"';};
 const csv=[['العنصر','المحتوى'],...rows.map((el,i)=>[String(i+1),el.innerText.replace(/\s+/g,' ').trim()])].map(row=>row.map(safeCsv).join(',')).join('\r\n');
 const blob=new Blob(['\ufeff'+csv],{type:'text/csv;charset=utf-8;'});
 const url=URL.createObjectURL(blob),a=document.createElement('a');a.href=url;a.download='maaref-'+role+'-'+new Date().toISOString().slice(0,10)+'.csv';document.body.appendChild(a);a.click();a.remove();URL.revokeObjectURL(url);status.textContent='تم تجهيز ملف CSV للعناصر الظاهرة';
});
bar.querySelector('#mrfDashboardTop').addEventListener('click',()=>window.scrollTo({top:0,behavior:'smooth'}));
if(role==='restaurant'){
 const quick=document.createElement('div');quick.className='maaref-dash-tools';quick.style.marginTop='0';quick.innerHTML='<strong style="font-size:12px;color:#66766d">انتقال سريع:</strong><button type="button" data-page-go="orders">📦 الطلبات والتجهيز</button><button type="button" data-page-go="menu">🍽️ المنيو والإضافات</button><button type="button" data-page-go="hours">🕒 مواعيد العمل</button>';
 bar.insertAdjacentElement('afterend',quick);
 quick.addEventListener('click',e=>{const b=e.target.closest('[data-page-go]');if(!b)return;document.querySelector('[data-page="'+b.dataset.pageGo+'"]')?.click();window.scrollTo({top:0,behavior:'smooth'});});
}
if(role==='supervisor'){
 const quick=document.createElement('div');quick.className='maaref-dash-tools';quick.style.marginTop='0';quick.innerHTML='<strong style="font-size:12px;color:#66766d">مساندة:</strong><button type="button" id="mrfOpenSupport">💬 فتح مركز الدعم</button><button type="button" id="mrfFocusModules">🧩 أقسام عملي</button>';
 bar.insertAdjacentElement('afterend',quick);
 quick.querySelector('#mrfOpenSupport').addEventListener('click',()=>location.href='./support.html');
 quick.querySelector('#mrfFocusModules').addEventListener('click',()=>document.querySelector('#moduleCards')?.scrollIntoView({behavior:'smooth',block:'start'}));
}
if(role==='admin'){
 const quick=document.createElement('div');quick.className='maaref-dash-tools';quick.style.marginTop='0';quick.innerHTML='<strong style="font-size:12px;color:#66766d">وصول سريع:</strong><button type="button" data-go="foodOrders">🍽️ طلبات المطاعم</button><button type="button" data-go="support">💬 الدعم</button><button type="button" data-go="notifications">🔔 الإشعارات</button><button type="button" data-go="couriers">🛵 المندوبون</button>';
 bar.insertAdjacentElement('afterend',quick);
 if(role==='admin'){quick.hidden=bar.hidden;new MutationObserver(()=>{bar.hidden=mount.classList.contains('hidden');quick.hidden=bar.hidden;}).observe(mount,{attributes:true,attributeFilter:['class']});}
 quick.addEventListener('click',e=>{const b=e.target.closest('[data-go]');if(!b)return;const page=b.dataset.go,group=page==='foodOrders'||page==='couriers'?'operations':'platform';document.querySelector('[data-admin-group="'+group+'"]')?.click();document.querySelector('#adminSubnav [data-page="'+page+'"]')?.click();window.scrollTo({top:0,behavior:'smooth'});});
}
if(role==='support'){
 const quick=document.createElement('div');quick.className='maaref-dash-tools';quick.style.marginTop='0';quick.innerHTML='<strong style="font-size:12px;color:#66766d">تصفية سريعة:</strong><button type="button" data-status="open">الجديدة</button><button type="button" data-status="assigned">المستلمة</button><button type="button" data-status="">كل الحالات المفتوحة</button>';
 bar.insertAdjacentElement('afterend',quick);
 quick.addEventListener('click',e=>{const b=e.target.closest('[data-status]');if(!b)return;const f=document.querySelector('#filterStatus');if(f){f.value=b.dataset.status;f.dispatchEvent(new Event('change',{bubbles:true}));document.querySelector('#refresh')?.click();}});
}
const observer=new MutationObserver(()=>{if(search.value)applySearch();});
observer.observe(document.body,{childList:true,subtree:true});
applySearch();
document.addEventListener('keydown',e=>{if((e.ctrlKey||e.metaKey)&&e.key.toLowerCase()==='k'&&!e.altKey){e.preventDefault();search.focus();}});
})();