(()=>{'use strict';
const FLOW_STEPS=[
 {id:'identity',title:'البيانات الأساسية',hint:'أدخل اسم الجهة ونوع الحساب وبيانات التعريف.'},
 {id:'location',title:'الموقع والتواصل',hint:'حدد الموقع ووسائل التواصل ونطاق التغطية.'},
 {id:'service',title:'النشاط والخدمات',hint:'حدد التخصصات والخدمات والتفاصيل التشغيلية.'},
 {id:'settings',title:'التفاصيل والإعدادات',hint:'أكمل بقية الإعدادات والبيانات المساندة.'},
 {id:'review',title:'المراجعة النهائية',hint:'راجع البيانات قبل إرسال النموذج.'}
];
function fieldGroup(wrap){
 if(wrap.dataset.maarefStep)return wrap.dataset.maarefStep;
 const el=wrap.querySelector('input,select,textarea'),name=String(el?.name||el?.id||'').toLowerCase(),label=String(wrap.querySelector('label')?.textContent||wrap.textContent||'');
 if(/name|title|account_type|role|email|password|full.?name|اسم|نوع النشاط|المسمى/.test(name+' '+label))return'identity';
 if(/city|area|address|location|phone|whatsapp|service_areas|region|map|محافظة|مدينة|منطقة|عنوان|تواصل|هاتف|واتساب|موقع/.test(name+' '+label))return'location';
 if(/special|category|service|activity|description|skill|industry|تخصص|خدمة|نشاط|وصف|مجال/.test(name+' '+label))return'service';
 return'settings';
}
function init(form){
 if(form.dataset.maarefStepReady==='true')return;
 const wrappers=[...form.querySelectorAll('.field')].filter(el=>!el.parentElement.closest('.field'));
 if(wrappers.length<3)return;
 form.dataset.maarefStepReady='true';form.noValidate=true;
 const actions=wrappers.filter(w=>w.querySelector('button[type="submit"],input[type="submit"]'));
 const fields=wrappers.filter(w=>!actions.includes(w));
 const groups=['identity','location','service','settings'].map(id=>({id,...FLOW_STEPS.find(x=>x.id===id),nodes:fields.filter(w=>fieldGroup(w)===id)})).filter(x=>x.nodes.length);
 const steps=[...groups,{...FLOW_STEPS.find(x=>x.id==='review'),id:'review',nodes:[]}];
 let current=0;
 const root=document.createElement('section');root.className='maaref-step-flow';root.setAttribute('aria-label','خطوات إكمال النموذج');
 const progress=document.createElement('div');progress.className='maaref-step-progress';
 const heading=document.createElement('h3');heading.className='maaref-step-title';
 const hint=document.createElement('p');hint.className='maaref-step-hint';
 const summary=document.createElement('div');summary.className='maaref-step-summary';summary.hidden=true;
 const status=document.createElement('p');status.className='maaref-step-status';status.setAttribute('role','status');status.setAttribute('aria-live','polite');
 const controls=document.createElement('div');controls.className='maaref-step-controls';
 const back=document.createElement('button');back.type='button';back.className='light';back.textContent='السابق';
 const next=document.createElement('button');next.type='button';next.textContent='التالي';
 controls.append(back,next);form.insertBefore(root,form.firstChild);root.append(progress,heading,hint,summary,status,controls);
 const style=document.createElement('style');style.textContent='.maaref-step-flow{border:1px solid #dce7df;background:#f8fbf9;border-radius:13px;padding:13px;margin:0 0 14px}.maaref-step-progress{display:grid;grid-template-columns:repeat(5,minmax(0,1fr));gap:5px}.maaref-step-chip{font:600 11px Tahoma,Arial;text-align:center;padding:7px 3px;border-radius:7px;background:#e9efeb;color:#617168}.maaref-step-chip.active{background:#176b4a;color:#fff}.maaref-step-chip.done{background:#dceee3;color:#176b4a}.maaref-step-title{font-size:16px;margin:12px 0 4px}.maaref-step-hint,.maaref-step-status{font-size:12px;color:#66766d;margin:4px 0 10px}.maaref-step-controls{display:flex;justify-content:space-between;gap:8px;margin-top:10px}.maaref-step-controls button{border:0;border-radius:8px;padding:10px 16px;cursor:pointer}.maaref-step-summary{display:grid;grid-template-columns:repeat(2,minmax(0,1fr));gap:7px}.maaref-step-summary article{background:#fff;border:1px solid #e0e8e3;border-radius:8px;padding:8px;overflow-wrap:anywhere}.maaref-step-summary b{display:block;font-size:11px;color:#66766d}.maaref-step-summary span{font-size:13px;white-space:pre-wrap}.maaref-step-flow [hidden]{display:none!important}@media(max-width:560px){.maaref-step-progress{grid-template-columns:repeat(2,minmax(0,1fr))}.maaref-step-summary{grid-template-columns:1fr}}';
 if(!document.getElementById('maaref-step-flow-style')){style.id='maaref-step-flow-style';document.head.append(style)}
 function validate(nodes){for(const wrap of nodes){for(const el of wrap.querySelectorAll('input,select,textarea')){if(el.required&&(!String(el.value||'').trim()||!el.checkValidity())){el.focus();status.textContent='أكمل الحقول المطلوبة في هذه الخطوة قبل الانتقال.';return false}}}return true}
 function render(){
  const step=steps[current],review=step.id==='review';
  progress.replaceChildren();steps.forEach((item,i)=>{const chip=document.createElement('span');chip.className='maaref-step-chip '+(i===current?'active':i<current?'done':'');chip.textContent=(i+1)+'. '+item.title;progress.append(chip)});
  heading.textContent=step.title;hint.textContent=step.hint;summary.hidden=!review;
  fields.forEach(w=>w.hidden=review||!step.nodes.includes(w));actions.forEach(w=>w.hidden=!review);
  if(review){summary.replaceChildren();fields.forEach(w=>{const label=w.querySelector('label')?.textContent||w.querySelector('input,select,textarea')?.name||'حقل';const value=w.querySelector('input,select,textarea')?.value||'لم يتم إدخال قيمة';const card=document.createElement('article'),b=document.createElement('b'),span=document.createElement('span');b.textContent=label;span.textContent=value;card.append(b,span);summary.append(card)})}
  back.disabled=current===0;next.textContent=review?'تمت المراجعة':'التالي';next.disabled=review;status.textContent='';
 }
 back.addEventListener('click',()=>{current=Math.max(0,current-1);render()});
 next.addEventListener('click',()=>{if(current>=steps.length-1)return;if(!validate(steps[current].nodes))return;current=Math.min(steps.length-1,current+1);render()});
 form.addEventListener('submit',e=>{
  if(current!==steps.length-1){e.preventDefault();e.stopImmediatePropagation();status.textContent='أكمل الخطوات بالترتيب، ثم راجع البيانات قبل الإرسال.';return}
  const invalid=fields.flatMap(w=>[...w.querySelectorAll('input,select,textarea')]).find(el=>el.required&&(!String(el.value||'').trim()||!el.checkValidity()));
  if(invalid){e.preventDefault();e.stopImmediatePropagation();const wrap=invalid.closest('.field');const group=fieldGroup(wrap);current=Math.max(0,steps.findIndex(x=>x.id===group));render();invalid.focus();status.textContent='هناك بيانات مطلوبة غير مكتملة. رجعناك للخطوة الخاصة بها.'}
 },true);
 render();
}
function start(){document.querySelectorAll('form[data-maaref-step-flow]').forEach(init)}
if(document.readyState==='loading')document.addEventListener('DOMContentLoaded',start,{once:true});else start();
window.MaarefStepFlow={init,start};
})();