self.addEventListener('push',event=>{
 let data={title:'معارف',body:'لديك إشعار جديد',url:'./customer.html'};
 try{if(event.data)data={...data,...event.data.json()};}catch(_){if(event.data)data.body=event.data.text();}
 event.waitUntil(self.registration.showNotification(data.title||'معارف',{
  body:data.body||'لديك إشعار جديد',tag:data.tag||'maaref-'+(data.notification_id||Date.now()),
  data:{url:data.url||'./customer.html'},dir:'rtl',lang:'ar'
 }));
});
self.addEventListener('notificationclick',event=>{
 event.notification.close();
 const target=new URL(event.notification.data?.url||'./customer.html',self.registration.scope).href;
 event.waitUntil(clients.matchAll({type:'window',includeUncontrolled:true}).then(list=>{
  for(const client of list){if(new URL(client.url).origin===self.location.origin){client.navigate(target);return client.focus();}}
  return clients.openWindow(target);
 }));
});