/* Maaref delivery maps and road routing.
 * Leaflet + OpenStreetMap tiles; OSRM public demo is for development/testing only.
 * Production must use a contracted or self-hosted routing endpoint with an SLA.
 */
(function(){
 'use strict';
 const LEAFLET_CSS=['https://cdn.jsdelivr.net/npm/leaflet@1.9.4/dist/leaflet.css','https://unpkg.com/leaflet@1.9.4/dist/leaflet.css'];
 const LEAFLET_JS=['https://cdn.jsdelivr.net/npm/leaflet@1.9.4/dist/leaflet.js','https://unpkg.com/leaflet@1.9.4/dist/leaflet.js'];
 const OSRM_BASE='https://router.project-osrm.org';
 let leafletPromise=null;
 const maps=new Map();
 const mapResults=new Map();
 const routeCache=new Map();
 const ROUTE_CACHE_MS=10*60*1000;
 function loadLeaflet(){
  if(window.L)return Promise.resolve(window.L);
  if(leafletPromise)return leafletPromise;
  leafletPromise=new Promise((resolve,reject)=>{
   let css=document.querySelector('link[data-maaref-leaflet]');
   if(!css){
    css=document.createElement('link');css.rel='stylesheet';css.href=LEAFLET_CSS[0];css.dataset.maarefLeaflet='1';
    css.onerror=()=>{if(css.href!==LEAFLET_CSS[1])css.href=LEAFLET_CSS[1];};
    document.head.appendChild(css);
   }
   // Discard stale/failed script tags. Reusing a failed tag can leave the loader
   // waiting forever on mobile browsers and cached service-worker responses.
   document.querySelectorAll('script[data-maaref-leaflet]').forEach(node=>node.remove());
   let index=0,settled=false;
   const fail=()=>{if(settled)return;settled=true;leafletPromise=null;reject(new Error('تعذر تحميل مكتبة الخرائط؛ تحقق من اتصال الإنترنت ثم أعد المحاولة'))};
   const tryNext=()=>{
    if(settled)return;
    if(window.L){settled=true;resolve(window.L);return;}
    if(index>=LEAFLET_JS.length){fail();return;}
    const script=document.createElement('script');
    script.src=LEAFLET_JS[index++];script.async=true;script.dataset.maarefLeaflet='1';
    const timeout=setTimeout(()=>{script.remove();tryNext();},3000);
    script.onload=()=>{clearTimeout(timeout);if(window.L){settled=true;script.dataset.maarefLoaded='1';resolve(window.L);}else{script.remove();tryNext();}};
    script.onerror=()=>{clearTimeout(timeout);script.remove();tryNext();};
    document.head.appendChild(script);
   };
   tryNext();
  });
  return leafletPromise;
 }
 function valid(p){return p&&Number.isFinite(Number(p.lat))&&Number.isFinite(Number(p.lng))&&Math.abs(Number(p.lat))<=90&&Math.abs(Number(p.lng))<=180;}
 function point(p){return [Number(p.lat),Number(p.lng)];}
 function getCurrentPosition(options){
  return new Promise((resolve,reject)=>{
   if(!navigator.geolocation)return reject(new Error('تحديد الموقع غير مدعوم على هذا الجهاز'));
   navigator.geolocation.getCurrentPosition(x=>resolve({lat:x.coords.latitude,lng:x.coords.longitude,accuracy:x.coords.accuracy}),reject,
    Object.assign({enableHighAccuracy:true,timeout:15000,maximumAge:30000},options||{}));
  });
 }
 async function getRoadRoute(from,to,profile){
  if(!valid(from)||!valid(to))throw new Error('إحداثيات الاستلام والتسليم غير مكتملة');
  const key=[profile||'driving',Number(from.lat).toFixed(3),Number(from.lng).toFixed(3),Number(to.lat).toFixed(3),Number(to.lng).toFixed(3)].join(':');
  const cached=routeCache.get(key);
  if(cached&&Date.now()-cached.savedAt<ROUTE_CACHE_MS)return cached.value;
  const url=OSRM_BASE+'/route/v1/'+(profile||'driving')+'/'+Number(from.lng)+','+Number(from.lat)+';'+Number(to.lng)+','+Number(to.lat)+'?overview=simplified&geometries=geojson&steps=true';
  const controller=new AbortController(),timeout=setTimeout(()=>controller.abort(),7000);
  let response;try{response=await fetch(url,{headers:{'Accept':'application/json'},signal:controller.signal});}finally{clearTimeout(timeout);}
  if(!response.ok)throw new Error('خدمة حساب الطريق غير متاحة الآن');
  const data=await response.json(),route=data.routes&&data.routes[0];
  if(data.code!=='Ok'||!route)throw new Error('لم يتم العثور على طريق صالح بين الموقعين');
  const value={distanceKm:route.distance/1000,durationMinutes:route.duration/60,geometry:route.geometry,steps:route.legs?.[0]?.steps||[],provider:'osrm'};
  if(routeCache.size>150)routeCache.delete(routeCache.keys().next().value);
  routeCache.set(key,{savedAt:Date.now(),value});

  return value;
 }
 async function getOptimizedMultiStopRoute(origin,stops,profile){
  if(!valid(origin)||!Array.isArray(stops)||stops.length<2||stops.length>4)throw new Error('تحسين الجولة يتطلب موقعك ومهمتين إلى أربع نقاط توقف كحد أقصى');
  const ids=new Set();
  const normalized=stops.map(stop=>{
   const id=String(stop?.id||'').trim(),p=stop?.point;
   if(!id||ids.has(id)||!valid(p))throw new Error('بيانات نقاط الجولة غير مكتملة أو مكررة');
   ids.add(id);
   return Object.assign({},stop,{id,point:{lat:Number(p.lat),lng:Number(p.lng)},after:Array.isArray(stop.after)?stop.after.map(String):[]});
  });
  for(const stop of normalized)for(const dependency of stop.after)if(!ids.has(dependency)||dependency===stop.id)throw new Error('ترتيب الجولة يحتوي على اعتماد غير صالح');
  const allPoints=[origin,...normalized.map(s=>s.point)];
  const coordinates=allPoints.map(p=>Number(p.lng)+','+Number(p.lat)).join(';');
  const mode=profile||'driving';
  const request=async url=>{
   const controller=new AbortController(),timeout=setTimeout(()=>controller.abort(),8000);
   let response;
   try{response=await fetch(url,{headers:{'Accept':'application/json'},signal:controller.signal});}
   finally{clearTimeout(timeout);}
   if(!response.ok)throw new Error('خدمة تحسين الجولة غير متاحة الآن');
   const data=await response.json();
   if(data.code!=='Ok')throw new Error('تعذر حساب مصفوفة الطرق للجولة');
   return data;
  };
  const table=await request(OSRM_BASE+'/table/v1/'+mode+'/'+coordinates+'?annotations=duration,distance');
  const durations=table.durations,distances=table.distances;
  if(!Array.isArray(durations)||!Array.isArray(distances))throw new Error('مصفوفة المسافات غير مكتملة');
  let best=null;
  const search=(order,remaining,totalDuration,totalDistance,last)=>{
   if(!remaining.length){
    if(!best||totalDuration<best.duration)best={order:order.slice(),duration:totalDuration,distance:totalDistance};
    return;
   }
   for(const index of remaining){
    const stop=normalized[index],visited=order.map(i=>normalized[i].id);
    if(stop.after.some(dependency=>!visited.includes(dependency)))continue;
    const duration=durations[last][index+1],distance=distances[last][index+1];
    if(!Number.isFinite(duration)||!Number.isFinite(distance))continue;
    if(best&&totalDuration+duration>=best.duration)continue;
    search(order.concat(index),remaining.filter(i=>i!==index),totalDuration+duration,totalDistance+distance,index+1);
   }
  };
  search([],normalized.map((_,i)=>i),0,0,0);
  if(!best)throw new Error('لا يوجد ترتيب آمن يحقق أولوية الاستلام والتسليم');
  const orderedStops=best.order.map(i=>normalized[i]);
  const routeCoordinates=[origin,...orderedStops.map(s=>s.point)].map(p=>Number(p.lng)+','+Number(p.lat)).join(';');
  const route=await request(OSRM_BASE+'/route/v1/'+mode+'/'+routeCoordinates+'?overview=simplified&geometries=geojson&steps=true');
  const result=route.routes?.[0];
  if(!result)throw new Error('تعذر رسم المسار المحسن');
  return {
   orderedStops,distanceKm:result.distance/1000,durationMinutes:result.duration/60,
   geometry:result.geometry,steps:(result.legs||[]).flatMap(leg=>leg.steps||[]),
   provider:'osrm',stopCount:orderedStops.length
  };
 }
 async function mountMap(containerId,options){
  const el=document.getElementById(containerId);if(!el)return null;
  const opts=options||{},L=await loadLeaflet();
  let map=maps.get(containerId),result=mapResults.get(containerId);
  el.style.minHeight=opts.height||'280px';el.style.width='100%';el.style.borderRadius='12px';
  if(map){
   result?.routeLayer&&map.removeLayer(result.routeLayer);
   Object.values(result?.markers||{}).forEach(marker=>{try{map.removeLayer(marker);}catch(_){}});
   if(map._maarefClickHandler)map.off('click',map._maarefClickHandler);
   if(valid(opts.center))map.setView(point(opts.center),opts.zoom||map.getZoom(),{animate:false});
  }else{
   map=L.map(el,{scrollWheelZoom:false,preferCanvas:true,fadeAnimation:false,markerZoomAnimation:false}).setView(valid(opts.center)?point(opts.center):[30.0444,31.2357],opts.zoom||12);
   maps.set(containerId,map);
   let tileErrors=0,activeTiles=null,tileFallbackUsed=false;
   const attachTiles=(fallback=false)=>{
    const url=fallback?'https://{s}.basemaps.cartocdn.com/light_all/{z}/{x}/{y}{r}.png':'https://{s}.tile.openstreetmap.org/{z}/{x}/{y}.png';
    activeTiles=L.tileLayer(url,{maxZoom:19,subdomains:fallback?'abcd':undefined,attribution:fallback?'© OpenStreetMap contributors © CARTO':'© OpenStreetMap contributors',updateWhenIdle:true,updateWhenZooming:false,keepBuffer:1,detectRetina:false}).addTo(map);
    activeTiles.on('tileerror',()=>{
     tileErrors++;
     if(tileErrors>=3&&!tileFallbackUsed){tileFallbackUsed=true;map.removeLayer(activeTiles);attachTiles(true);}
    });
   };
   attachTiles();
  }
  result={map,markers:{},routeLayer:null};mapResults.set(containerId,result);
  const addMarker=(key,p,label,draggable)=>{
   if(!valid(p))return null;
   const marker=L.marker(point(p),{draggable:!!draggable}).addTo(map).bindPopup(label||'الموقع');
   if(draggable&&typeof opts.onPointChange==='function')marker.on('dragend',()=>{const q=marker.getLatLng();opts.onPointChange({lat:q.lat,lng:q.lng});});
   result.markers[key]=marker;return marker;
  };
  if(valid(opts.current))addMarker('current',opts.current,'موقعك الحالي');
  if(valid(opts.pickup))addMarker('pickup',opts.pickup,'نقطة الاستلام',opts.editable==='pickup');
  if(valid(opts.dropoff))addMarker('dropoff',opts.dropoff,'نقطة التسليم',opts.editable==='dropoff');
  if(Array.isArray(opts.stops))opts.stops.forEach((stop,index)=>addMarker('stop_'+String(stop.id||index),stop.point,stop.label||('نقطة توقف '+(index+1)),false));
  if(opts.editable==='pickup'||opts.editable==='dropoff'){
   map._maarefClickHandler=e=>{const p={lat:e.latlng.lat,lng:e.latlng.lng};addMarker(opts.editable,p,opts.editable==='pickup'?'نقطة الاستلام':'نقطة التسليم',true);opts.onPointChange?.(p);};
   map.on('click',map._maarefClickHandler);
  }
  const points=Object.values(result.markers).map(m=>m.getLatLng());
  if(points.length>1)map.fitBounds(L.latLngBounds(points).pad(.2));
  else if(points.length===1)map.setView(points[0],opts.zoom||15,{animate:false});
  if(opts.optimizedRoute?.geometry){
   result.route=opts.optimizedRoute;
   result.routeLayer=L.geoJSON(opts.optimizedRoute.geometry,{style:{color:'#176b4a',weight:5,opacity:.82}}).addTo(map);
   if(points.length)map.fitBounds(L.latLngBounds(points).pad(.2));
  }else if(valid(opts.from)&&valid(opts.to)){
   getRoadRoute(opts.from,opts.to,opts.profile||'driving').then(route=>{
    if(maps.get(containerId)!==map||mapResults.get(containerId)!==result||!el.isConnected)return;
    result.route=route;result.routeLayer=L.geoJSON(route.geometry,{style:{color:'#176b4a',weight:5,opacity:.82}}).addTo(map);
    if(!points.length)map.fitBounds(result.routeLayer.getBounds().pad(.15));
    if(typeof opts.onRoute==='function')opts.onRoute(route,result);
   }).catch(error=>{result.routeError=error;if(typeof opts.onRouteError==='function')opts.onRouteError(error);});
  }
  if(typeof ResizeObserver!=='undefined'&&!map._maarefResizeObserver){
   const observer=new ResizeObserver(()=>{if(el.isConnected&&el.offsetWidth>0&&el.offsetHeight>0)map.invalidateSize({pan:false});});
   observer.observe(el);map._maarefResizeObserver=observer;
  }
  const refreshMapSize=()=>{if(el.isConnected&&el.offsetWidth>0&&el.offsetHeight>0)map.invalidateSize({pan:false});};
  requestAnimationFrame(refreshMapSize);setTimeout(refreshMapSize,180);
  return result;
 }
 function navigationUrl(destination,origin){
  if(!valid(destination))return '';
  const base='https://www.google.com/maps/dir/?api=1&destination='+encodeURIComponent(Number(destination.lat)+','+Number(destination.lng));
  return base+(valid(origin)?'&origin='+encodeURIComponent(Number(origin.lat)+','+Number(origin.lng))+'&travelmode=driving':'');
 }
 window.MaarefRouting={getCurrentPosition,getRoadRoute,getOptimizedMultiStopRoute,mountMap,navigationUrl,isValidPoint:valid};
})();