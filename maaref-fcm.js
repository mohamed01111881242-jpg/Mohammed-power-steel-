(()=>{'use strict';
const cap=window.Capacitor,plugin=cap?.Plugins?.PushNotifications;
if(!cap?.isNativePlatform?.()||!plugin)return;
let registered=false,token=null;
const emit=(name,detail)=>window.dispatchEvent(new CustomEvent(name,{detail}));
async function register(){
 const status=document.getElementById('maaref-fcm-status');
 try{
  const permission=await plugin.checkPermissions();let receive=permission.receive;
  if(receive!=='granted'){const requested=await plugin.requestPermissions();receive=requested.receive;}
  if(receive!=='granted')throw new Error('لم يتم السماح بإشعارات الهاتف');
  if(!registered){
   plugin.addListener('registration',event=>{token=event?.value||null;emit('maaref:fcm-token',{token,platform:'android'});if(status)status.textContent=token?'تم تسجيل الجهاز لدى Firebase؛ انتظار ربطه بحسابك في معارف.':'لم يصل رمز الجهاز بعد.';});
   plugin.addListener('registrationError',event=>{emit('maaref:fcm-registration-error',{message:String(event?.error||'تعذر التسجيل')});if(status)status.textContent='تعذر تسجيل الجهاز في Firebase: '+String(event?.error||'خطأ غير معروف');});
   plugin.addListener('pushNotificationReceived',notification=>{emit('maaref:fcm-message',notification||{});if(notification?.title)window.dispatchEvent(new CustomEvent('maaref:native-notification',{detail:{title:notification.title,body:notification.body||''}}));});
   plugin.addListener('pushNotificationActionPerformed',action=>{emit('maaref:fcm-opened',action||{});const target=action?.notification?.data?.url||action?.notification?.data?.target_path;if(typeof target==='string'&&target.startsWith('/'))location.href=target;});
   registered=true;
  }
  await plugin.register();if(status)status.textContent='تم طلب تسجيل الجهاز لدى Firebase. سيظهر رمز الجهاز عند نجاح الاتصال.';button.disabled=true;
 }catch(error){if(status)status.textContent='تعذر تفعيل إشعارات Firebase: '+(error?.message||error);}
}
const button=document.createElement('button');button.type='button';button.textContent='تفعيل إشعارات Firebase';
button.style.cssText='position:fixed;z-index:2147483001;bottom:calc(env(safe-area-inset-bottom,0px) + 62px);left:14px;border:0;border-radius:24px;padding:11px 15px;background:#174d79;color:#fff;font:700 13px Tahoma,Arial;box-shadow:0 4px 16px #0003';
const status=document.createElement('span');status.id='maaref-fcm-status';
status.style.cssText='position:fixed;z-index:2147483001;bottom:calc(env(safe-area-inset-bottom,0px) + 108px);left:14px;max-width:78vw;background:#fff;color:#234;border:1px solid #dce6ef;border-radius:8px;padding:7px 9px;font:11px Tahoma,Arial;display:block';
status.textContent='إشعارات Firebase غير مفعّلة بعد.';button.addEventListener('click',register);
const mount=()=>{if(!document.body.contains(button))document.body.append(button,status);};
if(document.readyState==='loading')document.addEventListener('DOMContentLoaded',mount,{once:true});else mount();
window.MaarefFCM={register,getToken:()=>token};
})();