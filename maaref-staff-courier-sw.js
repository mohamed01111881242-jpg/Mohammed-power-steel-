const CACHE='maaref-staff-courier-v3';
const FILES=['./index.html','./staff-courier.html','./maaref-staff-courier.webmanifest'];
self.addEventListener('install',event=>event.waitUntil(caches.open(CACHE).then(cache=>cache.addAll(FILES)).then(()=>self.skipWaiting())));
self.addEventListener('activate',event=>event.waitUntil(caches.keys().then(keys=>Promise.all(keys.filter(key=>key!==CACHE).map(key=>caches.delete(key)))).then(()=>self.clients.claim())));

self.addEventListener('push',event=>{
 let payload={};
 try{payload=event.data?event.data.json():{}}catch(_){payload={body:event.data?event.data.text():'لديك إشعار جديد'};}
 const title=String(payload.title||'معارف — إشعار المندوب').slice(0,120);
 const body=String(payload.body||'لديك تحديث جديد في التكليفات.').slice(0,300);
 const target=typeof payload.url==='string'?payload.url:'./staff-courier.html';
 event.waitUntil(self.registration.showNotification(title,{
  body,icon:'./icons/icon-192.png',badge:'./icons/icon-192.png',
  tag:String(payload.tag||'maaref-courier-notification').slice(0,100),
  data:{url:target}
 }));
});
self.addEventListener('notificationclick',event=>{
 event.notification.close();
 const raw=event.notification.data&&event.notification.data.url;
 let target=new URL('./staff-courier.html',self.location.origin).href;
 try{const candidate=new URL(typeof raw==='string'?raw:'./staff-courier.html',self.location.origin);if(candidate.origin===self.location.origin)target=candidate.href;}catch(_){}
 event.waitUntil(self.clients.matchAll({type:'window',includeUncontrolled:true}).then(list=>{
  for(const client of list){if(new URL(client.url).origin===self.location.origin)return client.navigate(target).then(()=>client.focus());}
  return self.clients.openWindow(target);
 }));
});
self.addEventListener('fetch',event=>{
 if(event.request.method!=='GET')return;
 const url=new URL(event.request.url);
 if(url.origin!==self.location.origin)return;
 const isPage=event.request.mode==='navigate'||url.pathname.endsWith('.html')||url.pathname.endsWith('/');
 if(isPage){
  event.respondWith(fetch(event.request,{cache:'no-store'}).then(response=>{
   if(response.ok){const copy=response.clone();caches.open(CACHE).then(cache=>cache.put(event.request,copy));}
   return response;
  }).catch(()=>caches.match(event.request)));
  return;
 }
 event.respondWith(caches.match(event.request).then(cached=>cached||fetch(event.request).then(response=>{
  if(response.ok){const copy=response.clone();caches.open(CACHE).then(cache=>cache.put(event.request,copy));}
  return response;
 }).catch(()=>cached||new Response('غير متاح دون اتصال',{status:503,headers:{'Content-Type':'text/plain; charset=utf-8'}}))));
});