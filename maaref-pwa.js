(()=>{'use strict';
if(!('serviceWorker' in navigator))return;
navigator.serviceWorker.register('./maaref-sw.js',{scope:'./'}).then(reg=>{reg.update().catch(()=>{});}).catch(err=>console.warn('Maaref service worker registration failed',err));
})();