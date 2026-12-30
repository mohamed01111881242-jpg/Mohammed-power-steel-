const CACHE_NAME='maaref-shell-v8';
// Cache only public app shells. Authenticated operational portals must stay network-only.
const SHELL=['./','./index.html','./customer.html','./app.html','./maaref.webmanifest','./maaref-icon.svg'];
const PROTECTED_PORTAL=/\\/(?:admin|provider|courier|business-tools|bus)\\.html$/i;
function isProtectedPortal(url){return PROTECTED_PORTAL.test(url.pathname);}

self.addEventListener('install',event=>{
 event.waitUntil(
  caches.open(CACHE_NAME)
   .then(cache=>Promise.all(SHELL.map(path=>cache.add(new URL(path,self.registration.scope).href).catch(()=>null))))
   .then(()=>self.skipWaiting())
 );
});

self.addEventListener('activate',event=>{
 event.waitUntil(
  caches.keys()
   .then(keys=>Promise.all(keys.filter(key=>key.startsWith('maaref-shell-')&&key!==CACHE_NAME).map(key=>caches.delete(key))))
   .then(()=>self.clients.claim())
 );
});

self.addEventListener('fetch',event=>{
 const req=event.request;
 if(req.method!=='GET')return;
 const url=new URL(req.url);
 if(url.origin!==self.location.origin)return;

 if(req.mode==='navigate'){
  event.respondWith((async()=>{
   // Never persist authenticated role portals in the offline cache.
   if(isProtectedPortal(url)){
    try{return await fetch(req,{cache:'no-store',redirect:'follow'});}
    catch(_){return await caches.match(new URL('./index.html',self.registration.scope).href) || Response.error();}
   }
   try{
    const response=await fetch(req,{cache:'no-store',redirect:'follow'});
    if(response.ok){
     const copy=response.clone();
     await caches.open(CACHE_NAME).then(cache=>cache.put(req,copy));
    }
    return response;
   }catch(_){
    return await caches.match(req,{ignoreSearch:true}) ||
     (url.pathname===new URL(self.registration.scope).pathname ? await caches.match(new URL('./index.html',self.registration.scope).href) : Response.error());
   }
  })());
  return;
 }

 if(/\.(?:css|js|webmanifest|svg|png|jpg|jpeg|webp)$/i.test(url.pathname)){
  event.respondWith((async()=>{
   const cached=await caches.match(req);
   try{
    const response=await fetch(req,{cache:'no-store'});
    if(response.ok){
     const copy=response.clone();
     await caches.open(CACHE_NAME).then(cache=>cache.put(req,copy));
    }
    return response;
   }catch(_){return cached||Response.error();}
  })());
 }
});

self.addEventListener('push',event=>{
 let data={title:'معارف',body:'لديك إشعار جديد',url:'./customer.html'};
 try{if(event.data)data={...data,...event.data.json()};}catch(_){if(event.data)data.body=event.data.text();}
 const critical=data.priority==='critical'||/(عاجل|تحذير|خطر|تأخير|متأخر|انتهت المهلة|طارئ|فشل|مطلوب تأكيدك|طلب ركاب جديد|مهمة توصيل جديدة|طلب طعام جديد|وصل طلب دعم جديد)/i.test(String(data.title||'')+' '+String(data.body||''));
 event.waitUntil(self.registration.showNotification(data.title||'معارف',{
  body:(critical?'⚠️ تنبيه مهم — ':'')+(data.body||'لديك إشعار جديد'),
  tag:data.tag||'maaref-'+(data.notification_id||Date.now()),
  renotify:critical,silent:false,requireInteraction:critical,
  vibrate:critical?[250,120,250,120,450]:[120,70,120],
  data:{url:data.url||'./customer.html',priority:critical?'critical':'normal'},
  dir:'rtl',lang:'ar',icon:'./maaref-icon.svg',badge:'./maaref-icon.svg'
 }));
});

self.addEventListener('notificationclick',event=>{
 event.notification.close();
 let target;
 try{
  target=new URL(event.notification.data?.url||'./customer.html',self.registration.scope);
  if(target.origin!==self.location.origin)throw new Error('invalid target');
  if(/courier(?:\.html)?$/i.test(target.pathname))target=new URL('./courier.html#courier-tasks',self.registration.scope);
 }catch(_){target=new URL('./customer.html',self.registration.scope);}
 event.waitUntil(self.clients.matchAll({type:'window',includeUncontrolled:true}).then(list=>{
  for(const client of list){
   if(new URL(client.url).origin===self.location.origin){
    client.navigate(target.href);
    return client.focus();
   }
  }
  return self.clients.openWindow(target.href);
 }));
});
