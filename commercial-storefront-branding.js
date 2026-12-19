(()=>{'use strict';
const URL='https://llkxjglbxxsrhagjfhqx.supabase.co';
const KEY='sb_publishable_Z4CXAYTHYLxM5jHWC42blQ_vMIJYqAY';
const $=id=>document.getElementById(id);
const safeColor=(v,fallback)=>/^#[0-9a-f]{6}$/i.test(v||'')?v:fallback;
async function boot(){
 const host=window.location.hostname.toLowerCase();
 if(!host||host==='localhost'||host.endsWith('.github.io'))return;
 const client=window.supabase?.createClient?.(URL,KEY);
 if(!client){$('brandStatus').textContent='تعذر تحميل خدمة الهوية الآن.';return;}
 try{
  const {data,error}=await client.rpc('commercial_public_branding_by_hostname',{p_hostname:host});
  if(error)throw error;
  if(!data){$('brandStatus').textContent='هذا الدومين غير مربوط بشركة مفعّلة أو لم يكتمل التحقق منه.';return;}
  document.documentElement.style.setProperty('--tenant-primary',safeColor(data.primary_color,'#202124'));
  document.documentElement.style.setProperty('--tenant-secondary',safeColor(data.secondary_color,'#F5B400'));
  $('tenantName').textContent=data.trade_name||'متجر الشركة';
  $('tenantTitle').textContent=(data.trade_name||'متجر الشركة')+' | الخدمات والطلبات';
  if(data.logo_url&&/^https:\/\//i.test(data.logo_url)){
   $('tenantLogo').src=data.logo_url;$('tenantLogo').hidden=false;
  }
  if(data.website_url&&/^https:\/\//i.test(data.website_url)){
   $('tenantWebsite').href=data.website_url;$('tenantWebsite').hidden=false;
  }
  $('brandStatus').textContent='هوية الشركة تم تحميلها من الدومين الموثق.';
  document.body.dataset.brandLoaded='true';
 }catch(e){$('brandStatus').textContent='تعذر تحميل هوية الشركة. حاول تحديث الصفحة.';console.error('Commercial branding bootstrap failed',e);}
}
boot();
})();