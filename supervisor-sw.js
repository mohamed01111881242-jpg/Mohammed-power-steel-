const CACHE='maaref-supervisor-shell-v2';
const SHELL=['./supervisor.html','./supervisor.webmanifest','./maaref-theme.css','./supervisor-icon.svg'];
self.addEventListener('install',event=>event.waitUntil(caches.open(CACHE).then(cache=>cache.addAll(SHELL))));
self.addEventListener('activate',event=>event.waitUntil(caches.keys().then(keys=>Promise.all(keys.filter(key=>key!==CACHE).map(key=>caches.delete(key))))));
self.addEventListener('fetch',event=>{
 const url=new URL(event.request.url);
 if(event.request.method!=='GET'||url.origin!==self.location.origin)return;
 if(url.pathname.endsWith('/supervisor.html')||url.pathname.endsWith('/supervisor.webmanifest')||url.pathname.endsWith('/supervisor-icon.svg')||url.pathname.endsWith('/maaref-theme.css')){
  event.respondWith(fetch(event.request).then(response=>{const copy=response.clone();caches.open(CACHE).then(cache=>cache.put(event.request,copy));return response;}).catch(()=>caches.match(event.request)));
 }
});
self.addEventListener('push',event=>{
 let data={title:'معارف المشرفين',body:'لديك إشعار جديد',url:'./supervisor.html'};
 try{if(event.data)data={...data,...event.data.json()};}catch(_){if(event.data)data.body=event.data.text();}
 const critical=data.priority==='critical'||/(عاجل|تحذير|خطر|تأخير|متأخر|انتهت المهلة|طارئ|فشل|مطلوب تأكيدك|بلاغ|استغاثة)/i.test(String(data.title||'')+' '+String(data.body||''));
 event.waitUntil(self.registration.showNotification(data.title||'معارف المشرفين',{
  body:(critical?'⚠️ تنبيه مهم — ':'')+(data.body||'لديك إشعار جديد'),
  tag:data.tag||'maaref-supervisor-'+(data.notification_id||Date.now()),
  renotify:critical,silent:false,requireInteraction:critical,
  vibrate:critical?[250,120,250,120,450]:[120,70,120],
  data:{url:data.url||'./supervisor.html',priority:critical?'critical':'normal'},
  dir:'rtl',lang:'ar',icon:'./supervisor-icon.svg',badge:'./supervisor-icon.svg'
 }));
});
self.addEventListener('notificationclick',event=>{
 event.notification.close();
 let target;
 try{target=new URL(event.notification.data?.url||'./supervisor.html',self.registration.scope);if(target.origin!==self.location.origin)throw new Error('invalid target');}
 catch(_){target=new URL('./supervisor.html',self.registration.scope);}
 event.waitUntil(self.clients.matchAll({type:'window',includeUncontrolled:true}).then(list=>{
  for(const client of list){if(new URL(client.url).origin===self.location.origin){client.navigate(target.href);return client.focus();}}
  return self.clients.openWindow(target.href);
 }));
});
