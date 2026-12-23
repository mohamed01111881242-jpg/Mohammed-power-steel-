const CACHE_NAME='maaref-shell-v9';
const SHELL=['./','./index.html','./customer.html','./provider.html','./courier.html','./app.html','./bus.html','./sports-customer-hub-preview.html','./qafla.html','./maaref.webmanifest','./maaref-icon.svg'];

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
 let data={title:'معارف',body:'لديك إشعار جديد',url:'./app.html#home'};
 try{if(event.data)data={...data,...event.data.json()};}catch(_){if(event.data)data.body=event.data.text();}
 const critical=data.priority==='critical'||/(عاجل|تحذير|خطر|تأخير|متأخر|انتهت المهلة|طارئ|فشل|مطلوب تأكيدك|طلب ركاب جديد|مهمة توصيل جديدة|طلب طعام جديد|وصل طلب دعم جديد)/i.test(String(data.title||'')+' '+String(data.body||''));
 event.waitUntil(self.registration.showNotification(data.title||'معارف',{
  body:(critical?'⚠️ تنبيه مهم — ':'')+(data.body||'لديك إشعار جديد'),
  tag:data.tag||'maaref-'+(data.notification_id||Date.now()),
  renotify:critical,silent:false,requireInteraction:critical,
  vibrate:critical?[250,120,250,120,450]:[120,70,120],
  data:{url:data.url||'./app.html#home',priority:critical?'critical':'normal'},
  dir:'rtl',lang:'ar',icon:'./maaref-icon.svg',badge:'./maaref-icon.svg'
 }));
});

self.addEventListener('notificationclick',event=>{
 event.notification.close();
 let target;
 try{
  const requested=new URL(event.notification.data?.url||'./app.html#home',self.registration.scope);
  if(requested.origin!==self.location.origin)throw new Error('invalid target');
  const path=requested.pathname.toLowerCase();
  if(/\/bus\.html$/.test(path))target=new URL('./app.html#bus',self.registration.scope);
  else if(/\/sports-customer-hub-preview\.html$/.test(path))target=new URL('./app.html#sports',self.registration.scope);
  else if(/\/customer\.html$/.test(path)){
   const hash=requested.hash.toLowerCase();
   target=new URL(hash.includes('customerinsights')?'./app.html#orders':hash.includes('account')?'./app.html#account':'./app.html#home',self.registration.scope);
  }else if(/\/app\.html$/.test(path))target=requested;
  else if(/\/(?:provider|courier|driver|work)\.html$/.test(path))target=requested;
  else target=new URL('./app.html#home',self.registration.scope);
 }catch(_){target=new URL('./app.html#home',self.registration.scope);}
 event.waitUntil(self.clients.matchAll({type:'window',includeUncontrolled:true}).then(async list=>{
  for(const client of list){
   if(new URL(client.url).origin===self.location.origin){
    await client.navigate(target.href);
    return client.focus();
   }
  }
  return self.clients.openWindow(target.href);
 }));
});
