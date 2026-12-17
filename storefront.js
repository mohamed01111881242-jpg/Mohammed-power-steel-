(()=>{'use strict';
const URL='https://llkxjglbxxsrhagjfhqx.supabase.co',KEY='sb_publishable_Z4CXAYTHYLxM5jHWC42blQ_vMIJYqAY';
const db=window.supabase?.createClient?.(URL,KEY),$=id=>document.getElementById(id);
const node=(tag,cls,text)=>{const e=document.createElement(tag);if(cls)e.className=cls;if(text!==undefined)e.textContent=String(text);return e;};
async function run(){
 if(!db)throw new Error('تعذر الاتصال بخدمة معارف');
 const slug=new URLSearchParams(location.search).get('slug');
 const args={p_slug:slug||null,p_host:slug?null:location.hostname.toLowerCase()};
 const {data,error}=await db.rpc('commercial_public_tenant_storefront',args);
 if(error)throw error;if(!data)throw new Error('الصفحة غير متاحة أو لم يتم نشرها بعد.');
 document.title=(data.brand_name||'متجر الشركة')+' | معارف';
 $('brand').textContent=data.brand_name||'متجر الشركة';
 $('subtitle').textContent='الصفحة الرسمية · الطلب والتواصل يتمان مباشرة مع النشاط';
 document.documentElement.style.setProperty('--brand',data.primary_color||'#176b4a');
 document.documentElement.style.setProperty('--accent',data.accent_color||'#d5a94e');
 if(data.logo_url){$('logo').src=data.logo_url;$('logo').hidden=false;}
 const root=$('restaurants');root.replaceChildren();
 for(const restaurant of data.restaurants||[]){
  const card=node('article','restaurant');card.append(node('h2','',restaurant.name));
  if(restaurant.description)card.append(node('p','muted',restaurant.description));
  card.append(node('p','muted',[restaurant.city,restaurant.phone].filter(Boolean).join(' · ')));
  const menu=node('div','menu');
  for(const item of restaurant.menu||[]){
   const row=node('div','item'),info=node('div',''),price=node('div','price',Number(item.price_egp).toLocaleString('ar-EG',{style:'currency',currency:'EGP'}));
   info.append(node('strong','',item.name));if(item.description)info.append(node('div','muted',item.description));info.append(node('small','muted',item.category||''));
   row.append(info,price);menu.append(row);
  }
  card.append(menu);root.append(card);
 }
 if(!root.children.length)throw new Error('لا توجد قوائم منشورة حاليًا.');
 $('state').remove();
}
run().catch(e=>{$('state').textContent=e.message||'تعذر تحميل الصفحة';});
})();