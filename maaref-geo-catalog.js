/* Maaref automatic Egypt city/area suggestions.
 * Reads only the activated geo catalog through geo_search_places.
 * Safe dormant mode: if the RPC/table is not deployed, existing text fields remain usable.
 * No external geocoding provider, API key, or paid service is used.
 */
(function(){
  'use strict';
  const SELECTORS=[
    'input[name="city"]','input[id="courierApplicantCity"]',
    'input[id="requestCity"]','input[id="deliveryDropoffCity"]',
    'input[id="fareArea"]','input[id="serviceArea"]',
    'input[id="courierApplicantAreas"]','input[id="freeCourierAreas"]',
    'input[name="area"]','input[name="service_areas"]','input[id="restaurantCity"]','input[data-geo-city]'
  ].join(',');
  const attached=new WeakSet();
  let client=null;
  function getClient(){
    if(client)return client;
    client=window.MAAREF_GEO_DB||window.MAAREF_TEMP_DB||window.MAAREF_AI_DB||window.MAAREF_ADMIN_DB||window.supabaseClient||window.db||null;
    if(!client){try{if(typeof db!=='undefined'&&db&&typeof db.rpc==='function')client=db;}catch(_){}}
    return client&&typeof client.rpc==='function'?client:null;
  }
  function addStyles(){
    if(document.getElementById('maaref-geo-autocomplete-style'))return;
    const style=document.createElement('style');style.id='maaref-geo-autocomplete-style';
    style.textContent='.mrf-geo-wrap{position:relative!important}.mrf-geo-list{position:absolute;z-index:10050;top:calc(100% + 5px);right:0;left:0;max-height:260px;overflow:auto;background:#fff;border:1px solid #d9e6dd;border-radius:12px;box-shadow:0 12px 30px #102f2420;padding:5px}.mrf-geo-option{display:block;width:100%;text-align:right;background:#fff!important;color:#193328!important;border:0;border-radius:8px;padding:10px 12px;min-height:42px;cursor:pointer}.mrf-geo-option:hover,.mrf-geo-option[aria-selected=true]{background:#edf6f0!important}.mrf-geo-option small{display:block;color:#718078;font-size:11px;font-weight:400}.mrf-geo-status{display:block;color:#718078;font-size:11px;margin-top:4px}';
    document.head.appendChild(style);
  }
  function attach(input){
    if(attached.has(input)||input.disabled||input.readOnly)return;
    attached.add(input);addStyles();
    const wrap=document.createElement('div');wrap.className='mrf-geo-wrap';
    input.parentNode.insertBefore(wrap,input);wrap.appendChild(input);
    const list=document.createElement('div');list.className='mrf-geo-list';list.hidden=true;list.setAttribute('role','listbox');list.id='mrf-geo-'+Math.random().toString(36).slice(2);
    const status=document.createElement('small');status.className='mrf-geo-status';status.setAttribute('aria-live','polite');
    wrap.append(list,status);input.setAttribute('autocomplete','off');input.setAttribute('role','combobox');input.setAttribute('aria-autocomplete','list');input.setAttribute('aria-expanded','false');input.setAttribute('aria-controls',list.id);
    let timer=null,rows=[],active=-1,requestNo=0;
    const close=()=>{list.hidden=true;input.setAttribute('aria-expanded','false');active=-1;};
    const choose=(row)=>{const name=row.display_name_ar||row.display_name||'';input.dataset.geoPlaceChanged='true';const multi=input.id==='courierApplicantAreas'||input.id==='freeCourierAreas'||input.name==='service_areas';input.dataset.geoAdminLevel=row.admin_level||'';if(multi){const rawNames=input.value.split(/[،,]/).map(x=>x.trim()).filter(Boolean);const selectedNames=JSON.parse(input.dataset.geoPlaceNames||'[]');const names=rawNames.filter((x,i)=>selectedNames.includes(x)||i<rawNames.length-1);if(!names.some(x=>x===name))names.push(name);input.value=names.join('، ');const ids=JSON.parse(input.dataset.geoPlaceIds||'[]');if(row.place_id&&!ids.includes(row.place_id)){ids.push(row.place_id);selectedNames.push(name);}input.dataset.geoPlaceIds=JSON.stringify(ids);input.dataset.geoPlaceNames=JSON.stringify(selectedNames);delete input.dataset.geoPlaceId;delete input.dataset.geoPlaceName;}else{input.value=name;input.dataset.geoPlaceId=row.place_id||'';input.dataset.geoPlaceName=name;delete input.dataset.geoPlaceIds;delete input.dataset.geoPlaceNames;}input.dispatchEvent(new Event('change',{bubbles:true}));window.dispatchEvent(new CustomEvent('maaref:geo-place-selected',{detail:{inputId:input.id||null,placeId:input.dataset.geoPlaceId||null,placeIds:JSON.parse(input.dataset.geoPlaceIds||'[]'),adminLevel:input.dataset.geoAdminLevel,displayNameAr:row.display_name_ar||'',displayName:row.display_name||''}}));status.textContent='تم اختيار المكان من دليل معارف الجغرافي.';close();};
    const render=items=>{rows=items||[];active=-1;list.replaceChildren();if(!rows.length){close();status.textContent='لا توجد نتائج مطابقة في دليل الأماكن المعتمد.';return;}
      rows.forEach((row,index)=>{const button=document.createElement('button');button.type='button';button.className='mrf-geo-option';button.setAttribute('role','option');button.setAttribute('aria-selected','false');const main=document.createElement('span');main.textContent=row.display_name_ar||row.display_name||'مكان';const sub=document.createElement('small');sub.textContent=({OSM:'مدينة / حي / قرية',ADM2:'مركز / قسم',ADM1:'محافظة'}[row.admin_level]||'مكان مسجل')+(row.display_name&&row.display_name_ar&&row.display_name!==row.display_name_ar?' · '+row.display_name:'');button.append(main,sub);button.addEventListener('mousedown',e=>e.preventDefault());button.addEventListener('click',()=>choose(row));list.append(button);});
      list.hidden=false;input.setAttribute('aria-expanded','true');status.textContent='اختر المكان الصحيح من القائمة.';
    };
    async function search(q,seq){const c=getClient();if(!c){status.textContent='دليل المدن سيعمل تلقائيًا بعد تفعيل كتالوج المواقع في قاعدة البيانات.';return;}
      try{const {data,error}=await c.rpc('geo_search_places',{p_country_iso3:'EGY',p_query:q,p_limit:15});if(seq!==requestNo)return;if(error)throw error;render(data||[]);}
      catch(error){if(seq!==requestNo)return;close();status.textContent=/geo_search_places|does not exist|schema cache|relation/i.test(String(error.message||error))?'كتالوج المدن لم يُفعّل بعد؛ لم يتم تغيير البيانات المدخلة.':'تعذر تحميل اقتراحات المدن مؤقتًا.';}
    }
    input.addEventListener('input',()=>{input.dataset.geoPlaceChanged='true';const hadPlace=Boolean(input.dataset.geoPlaceId||input.dataset.geoPlaceIds);const multi=input.id==='courierApplicantAreas'||input.id==='freeCourierAreas'||input.name==='service_areas';delete input.dataset.geoPlaceId;delete input.dataset.geoAdminLevel;delete input.dataset.geoPlaceName;if(multi){const currentNames=input.value.split(/[،,]/).map(x=>x.trim()).filter(Boolean);const ids=JSON.parse(input.dataset.geoPlaceIds||'[]');const selectedNames=JSON.parse(input.dataset.geoPlaceNames||'[]');const kept=selectedNames.map((name,index)=>({name,id:ids[index]})).filter(x=>x.id&&currentNames.includes(x.name));input.dataset.geoPlaceIds=JSON.stringify(kept.map(x=>x.id));input.dataset.geoPlaceNames=JSON.stringify(kept.map(x=>x.name));}else{delete input.dataset.geoPlaceIds;delete input.dataset.geoPlaceNames;}if(hadPlace)window.dispatchEvent(new CustomEvent('maaref:geo-place-cleared',{detail:{inputId:input.id||null}}));const q=input.value.trim();clearTimeout(timer);const seq=++requestNo;if(q.length<2){close();status.textContent='';return;}status.textContent='جارٍ البحث في مدن ومناطق مصر…';timer=setTimeout(()=>search(q,seq),260);});
    input.addEventListener('keydown',e=>{if(list.hidden)return;const opts=[...list.querySelectorAll('button')];if(e.key==='Escape'){close();return;}if(e.key==='ArrowDown'||e.key==='ArrowUp'){e.preventDefault();active=(active+(e.key==='ArrowDown'?1:-1)+opts.length)%opts.length;opts.forEach((b,i)=>b.setAttribute('aria-selected',String(i===active)));opts[active]?.scrollIntoView({block:'nearest'});}if(e.key==='Enter'&&active>=0){e.preventDefault();choose(rows[active]);}});
    input.addEventListener('blur',()=>setTimeout(close,130));
    input.addEventListener('focus',()=>{if(input.value.trim().length>=2&&!list.hidden)input.setAttribute('aria-expanded','true');});
  }
  function scan(root){(root||document).querySelectorAll(SELECTORS).forEach(attach);}
  function start(){
    document.addEventListener('reset',event=>{
      const form=event.target;
      if(!(form instanceof HTMLFormElement))return;
      form.querySelectorAll('input').forEach(input=>{
        delete input.dataset.geoPlaceId;
        delete input.dataset.geoPlaceName;
        delete input.dataset.geoPlaceIds;
        delete input.dataset.geoPlaceNames;
        delete input.dataset.geoAdminLevel;
        delete input.dataset.geoPlaceChanged;
      });
    });
    scan(document);new MutationObserver(mutations=>mutations.forEach(m=>m.addedNodes.forEach(n=>{if(n.nodeType===1){if(n.matches?.(SELECTORS))attach(n);scan(n);}}))).observe(document.documentElement,{childList:true,subtree:true});}
  if(document.readyState==='loading')document.addEventListener('DOMContentLoaded',start,{once:true});else start();
  window.MaarefGeoCatalog={refresh:()=>scan(document),version:'2026-12-28.1'};
})();