(()=>{'use strict';
const cap=window.Capacitor;
const plugin=cap?.Plugins?.LocalNotifications;
if(!cap?.isNativePlatform?.()||!plugin)return;
const CHANNEL='maaref_alerts';
let ready=false,serial=0;
async function initialize(){
 const permission=await plugin.checkPermissions();
 if(permission.display!=='granted')return false;
 await plugin.createChannel({id:CHANNEL,name:'تنبيهات معارف',description:'تنبيهات الطلبات والحجوزات والتحديثات المهمة',importance:5,visibility:1,sound:'default',vibrationPattern:[0,250,120,250]});
 ready=true;button.textContent='الإشعارات مفعّلة';button.disabled=true;button.style.opacity='.75';
 return true;
}
async function enable(){
 try{
  const current=await plugin.checkPermissions();
  if(current.display!=='granted'){
   const asked=await plugin.requestPermissions();
   if(asked.display!=='granted')throw new Error('لم يتم السماح بالإشعارات');
  }
  await initialize();
 }catch(error){status.textContent='تعذر تفعيل الإشعارات: '+(error?.message||error);status.style.display='block';}
}
const button=document.createElement('button');
button.type='button';button.textContent='تفعيل إشعارات التطبيق';
button.style.cssText='position:fixed;z-index:2147483000;bottom:calc(env(safe-area-inset-bottom,0px) + 14px);left:14px;border:0;border-radius:24px;padding:11px 15px;background:#145c42;color:#fff;font:700 13px Tahoma,Arial;box-shadow:0 4px 16px #0003';
const status=document.createElement('span');
status.style.cssText='position:fixed;z-index:2147483000;bottom:calc(env(safe-area-inset-bottom,0px) + 60px);left:14px;max-width:75vw;background:#fff;color:#234;border-radius:8px;padding:5px 8px;font:11px Tahoma,Arial;display:none';
button.addEventListener('click',enable);
initialize().catch(error=>{status.textContent='تعذر استعادة إعدادات الإشعارات: '+(error?.message||error);});
document.addEventListener('DOMContentLoaded',()=>{document.body.append(button,status);});
if(document.body){document.body.append(button,status);}
window.addEventListener('maaref:native-notification',async event=>{
 const detail=event.detail||{};
 if(!ready||!detail.title)return;
 try{
  await plugin.schedule({notifications:[{id:(Date.now()+(++serial))%2147483647,title:String(detail.title).slice(0,120),body:String(detail.body||'').slice(0,500),channelId:CHANNEL,schedule:{at:new Date(Date.now()+700)},sound:'default',smallIcon:'ic_stat_icon_config_sample',actionTypeId:'OPEN_APP'}]});
 }catch(error){status.textContent='تعذر عرض التنبيه: '+(error?.message||error);status.style.display='block';}
});
})();