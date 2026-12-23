(()=>{'use strict';
const URL='https://llkxjglbxxsrhagjfhqx.supabase.co',KEY='sb_publishable_Z4CXAYTHYLxM5jHWC42blQ_vMIJYqAY';
const db=window.supabase?.createClient?.(URL,KEY),$=id=>document.getElementById(id);
const node=(tag,cls,text)=>{const e=document.createElement(tag);if(cls)e.className=cls;if(text!==undefined)e.textContent=String(text);return e;};
let storefront=null,cart=[],cartRestaurant=null,cartPublicSlug=null,cartPublicHost=location.hostname.toLowerCase();
try{const saved=JSON.parse(sessionStorage.getItem('maaref_restaurant_checkout_cart')||'null');if(saved&&Array.isArray(saved.items)){cart=saved.items;cartRestaurant={id:saved.restaurantId,name:saved.restaurantName||'',city:saved.restaurantCity||''};cartPublicSlug=saved.publicSlug||null;cartPublicHost=saved.publicHost||cartPublicHost;}}catch(_){}
function persistCart(){try{if(cart.length&&cartRestaurant)sessionStorage.setItem('maaref_restaurant_checkout_cart',JSON.stringify({restaurantId:cartRestaurant.id,restaurantName:cartRestaurant.name,restaurantCity:cartRestaurant.city,publicSlug:storefront?.public_slug||cartPublicSlug,publicHost:cartPublicHost,items:cart}));else sessionStorage.removeItem('maaref_restaurant_checkout_cart');}catch(_){$('cartHint').textContent='تعذر حفظ السلة على هذا الجهاز.';}}
function renderCart(){
 persistCart();
 const count=cart.reduce((n,x)=>n+Number(x.quantity||0),0),total=cart.reduce((n,x)=>n+Number(x.lineTotal||0),0);
 $('cartStatus').textContent=cart.length?'🛒 '+count+' قطعة · '+total.toFixed(2)+' جنيه':'سلة الطعام فارغة.';
 $('cartHint').textContent=cart.length?'راجع الأصناف والكميات قبل إتمام الطلب. رسوم التوصيل تُحدد أثناء إتمام الطلب.':'اختار أصنافك من الفرع ثم أتمم الطلب.';
 const lines=$('cartLines');lines.replaceChildren();
 if(cart.length){
  const heading=node('div','cart-review-heading','مراجعة السلة · '+(cartRestaurant?.name||'الفرع المحدد'));lines.append(heading);
  cart.forEach((item,index)=>{
   const line=node('div','cart-review-line'),details=node('div','cart-review-details');
   details.append(node('strong','',item.name||'صنف'));
   details.append(node('small','muted',(item.variantName&&item.variantName!=='السعر الأساسي'?item.variantName+' · ':'')+Number(item.price||0).toFixed(2)+' جنيه'));
   if(Array.isArray(item.addons)&&item.addons.length)details.append(node('small','muted','الإضافات: '+item.addons.map(a=>a.name+' (+'+Number(a.price||0).toFixed(2)+')').join('، ')));
   const controls=node('div','cart-review-controls');
   const minus=node('button','cart-qty','−');minus.type='button';minus.dataset.cartAction='minus';minus.dataset.cartIndex=String(index);minus.setAttribute('aria-label','تقليل الكمية');
   const quantity=node('span','cart-quantity',String(item.quantity||1));
   const plus=node('button','cart-qty','+');plus.type='button';plus.dataset.cartAction='plus';plus.dataset.cartIndex=String(index);plus.setAttribute('aria-label','زيادة الكمية');
   const remove=node('button','cart-remove','حذف');remove.type='button';remove.dataset.cartAction='remove';remove.dataset.cartIndex=String(index);
   controls.append(minus,quantity,plus,remove);
   line.append(details,controls,node('strong','cart-line-total',Number(item.lineTotal||0).toFixed(2)+' ج'));lines.append(line);
  });
  const footer=node('div','cart-review-footer');footer.append(node('span','','إجمالي الطعام'),node('strong','',total.toFixed(2)+' جنيه'));lines.append(footer);
  const clear=node('button','cart-clear','إفراغ السلة');clear.type='button';clear.dataset.cartAction='clear';lines.append(clear);
 }else lines.append(node('div','cart-empty','لا توجد أصناف في السلة حتى الآن.'));
 $('checkoutButton').disabled=!cart.length;
}
function updateCart(action,index){
 if(action==='clear'){if(!confirm('هل تريد إفراغ السلة بالكامل؟'))return;cart=[];cartRestaurant=null;renderCart();return;}
 const item=cart[index];if(!item)return;
 if(action==='remove'){cart.splice(index,1);}
 else if(action==='plus')item.quantity=Math.min(50,Number(item.quantity||1)+1);
 else if(action==='minus'){item.quantity=Math.max(0,Number(item.quantity||1)-1);if(!item.quantity)cart.splice(index,1);}
 const current=cart[index];
 if(current)current.lineTotal=(Number(current.price||0)+Number(current.extrasTotal||0))*Number(current.quantity||1);
 if(!cart.length)cartRestaurant=null;
 renderCart();
}
function addItem(button){
 const restaurantId=button.dataset.restaurant,itemId=button.dataset.item;
 const restaurant=(storefront.restaurants||[]).find(x=>x.organization_id===restaurantId);
 const item=(restaurant?.menu||[]).find(x=>x.id===itemId);
 if(!restaurant||!item)return;
 if(cartRestaurant&&cartRestaurant.id!==restaurantId){
  if(!confirm('السلة الحالية من فرع آخر. هل تريد تفريغها والبدء مع هذا الفرع؟'))return;
  cart=[];
 }
 cartRestaurant={id:restaurantId,name:restaurant.name||'',city:restaurant.city||''};
 const card=button.closest('.menu-card');
 const variants=Array.isArray(item.price_options)?item.price_options:[];
 const variantIndex=Number(card.querySelector('[data-variant]')?.value||0),variant=variants[variantIndex];
 const chosen=[...card.querySelectorAll('input[data-addon]:checked')].map(el=>{
  const raw=(item.addons||[])[Number(el.dataset.addon)],a=typeof raw==='string'?{name:raw,price:0}:raw;
  return {name:a?.name||el.value,price:Number(a?.price||0)};
 });
 const quantity=Math.max(1,Math.min(50,Number(card.querySelector('[data-quantity]')?.value)||1));
 const unitPrice=Number(variant?variant.price:item.price_egp||0),extrasTotal=chosen.reduce((n,a)=>n+a.price,0);
 const lineTotal=(unitPrice+extrasTotal)*quantity;
 const cartKey=item.id+'|'+(variant?.name||'السعر الأساسي')+'|'+chosen.map(a=>a.name).sort().join(',');
 const existing=cart.find(x=>x.cartKey===cartKey);
 if(existing){existing.quantity=Math.min(50,existing.quantity+quantity);existing.lineTotal=(existing.price+existing.extrasTotal)*existing.quantity;}
 else cart.push({cartKey,name:item.name,itemId:item.id,variantName:variant?.name||'السعر الأساسي',price:unitPrice,quantity,addons:chosen,extrasTotal,lineTotal});
 renderCart();
}
async function run(){
 if(!db)throw new Error('تعذر الاتصال بخدمة معارف');
 const slug=new URLSearchParams(location.search).get('slug');
 const args={p_slug:slug||null,p_host:slug?null:location.hostname.toLowerCase()};
 const {data,error}=await db.rpc('commercial_public_tenant_storefront',args);
 if(error)throw error;if(!data)throw new Error('الصفحة غير متاحة أو لم يتم نشرها بعد.');
 storefront=data;
 cartPublicSlug=data.public_slug||cartPublicSlug;
 cartPublicHost=location.hostname.toLowerCase();
 document.title=(data.brand_name||'متجر الشركة')+' | معارف';
 $('brand').textContent=data.brand_name||'متجر الشركة';
 $('subtitle').textContent='الصفحة الرسمية · اختر الفرع والأصناف ثم أتمم طلبك';
 document.documentElement.style.setProperty('--brand',data.primary_color||'#176b4a');
 document.documentElement.style.setProperty('--accent',data.accent_color||'#d5a94e');
 if(data.logo_url){$('logo').src=data.logo_url;$('logo').hidden=false;}
 const root=$('restaurants');root.replaceChildren();
 for(const restaurant of data.restaurants||[]){
  const card=node('article','restaurant');card.append(node('h2','',restaurant.name));
  if(restaurant.description)card.append(node('p','muted',restaurant.description));
  card.append(node('p','muted',[restaurant.city,restaurant.phone].filter(Boolean).join(' · ')));
  const menu=node('div','menu');
  const categoryNav=node('nav','category-nav');
  const groupedMenu=new Map();
  const categoryRows=Array.isArray(restaurant.categories)?restaurant.categories.filter(c=>c&&c.name):[];
  for(const category of categoryRows)groupedMenu.set(category.name,[]);
  for(const item of restaurant.menu||[]){const category=String(item.category||'عام').trim()||'عام';if(!groupedMenu.has(category))groupedMenu.set(category,[]);groupedMenu.get(category).push(item);}
  for(const [category,items] of groupedMenu){
   const jump=node('button','category-chip',category+' · '+items.length);jump.type='button';jump.dataset.categoryTarget=category;categoryNav.append(jump);
   const section=node('section','menu-category');section.dataset.categorySection=category;
   const heading=node('div','category-heading');heading.append(node('h3','',category),node('small','muted',items.length+' أصناف'));section.append(heading);
   if(!items.length)section.append(node('p','muted','لا توجد أصناف متاحة حاليًا في هذا القسم.'));
   for(const item of items){
    const product=node('article','menu-card');
    if(item.image_url&&/^https:\/\//i.test(item.image_url)){const img=node('img','');img.src=item.image_url;img.alt=item.name;img.loading='lazy';product.append(img);}
    const row=node('div','item'),info=node('div',''),price=node('div','price',Number(item.price_egp).toLocaleString('ar-EG',{style:'currency',currency:'EGP'}));
    info.append(node('strong','',item.name));if(item.description)info.append(node('div','muted',item.description));
    row.append(info,price);product.append(row);
    const controls=node('div','menu-controls');
    const variants=Array.isArray(item.price_options)?item.price_options:[];
    const validVariants=variants.map((value,index)=>({value,index})).filter(entry=>entry.value&&entry.value.name);
    if(validVariants.length){const label=node('label','','اختار الحجم / الوجبة');const select=node('select');select.dataset.variant='';validVariants.forEach(({value,index})=>{const opt=node('option','',value.name+' — '+Number(value.price||0).toFixed(2)+' جنيه');opt.value=String(index);select.append(opt);});label.append(select);controls.append(label);}
    const addons=Array.isArray(item.addons)?item.addons:[];
    const validAddons=addons.map((value,index)=>({value,index})).filter(entry=>Boolean(entry.value));
    if(validAddons.length){const group=node('div','');group.append(node('small','muted','الإضافات الاختيارية'));validAddons.forEach(({value,index})=>{const a=typeof value==='string'?{name:value,price:0}:value;if(!a?.name)return;const label=node('label','addon-option');const input=node('input');input.type='checkbox';input.dataset.addon=String(index);input.value=a.name;label.append(input,node('span','',a.name+' + '+Number(a.price||0).toFixed(2)+' ج'));group.append(label);});controls.append(group);}
    const qty=node('label','','الكمية');const input=node('input');input.type='number';input.min='1';input.max='50';input.value='1';input.dataset.quantity='';qty.append(input);controls.append(qty);
    const add=node('button','','أضف للسلة');add.type='button';add.dataset.addItem='';add.dataset.restaurant=restaurant.organization_id;add.dataset.item=item.id;controls.append(add);
    product.append(controls);section.append(product);
   }
   menu.append(section);
  }
  if(categoryNav.children.length)card.append(categoryNav);
  card.append(menu);root.append(card);
 }
 if(!root.children.length)throw new Error('لا توجد قوائم منشورة حاليًا.');
 $('state').remove();renderCart();
}
$('restaurants').addEventListener('click',e=>{const jump=e.target.closest('[data-category-target]');if(jump){const card=jump.closest('.restaurant');const target=[...card.querySelectorAll('[data-category-section]')].find(section=>section.dataset.categorySection===jump.dataset.categoryTarget);target?.scrollIntoView({behavior:'smooth',block:'start'});return;}const button=e.target.closest('[data-add-item]');if(button)addItem(button);});
$('cartLines').addEventListener('click',e=>{const button=e.target.closest('[data-cart-action]');if(button)updateCart(button.dataset.cartAction,Number(button.dataset.cartIndex));});
$('checkoutButton').addEventListener('click',()=>{if(!cart.length||!cartRestaurant)return;persistCart();location.href='./restaurant-checkout.html';});
renderCart();
run().catch(e=>{$('state').textContent=e.message||'تعذر تحميل الصفحة';});
})();