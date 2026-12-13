(function(){
 const URL="https://llkxjglbxxsrhagjfhqx.supabase.co",KEY="sb_publishable_Z4CXAYTHYLxM5jHWC42blQ_vMIJYqAY";
 const TOKEN_KEY="maaref_referral_token_v1",VISITOR_KEY="maaref_referral_visitor_v1";
 let memoryToken=null;
 function safeGet(key){try{return localStorage.getItem(key);}catch(_){return null;}}
 function safeSet(key,value){try{localStorage.setItem(key,value);return true;}catch(_){return false;}}
 function safeRemove(key){try{localStorage.removeItem(key);}catch(_){}}
 function uuid(){return globalThis.crypto?.randomUUID?.()||"xxxxxxxx-xxxx-4xxx-yxxx-xxxxxxxxxxxx".replace(/[xy]/g,c=>{const r=Math.random()*16|0;return(c==="x"?r:(r&3|8)).toString(16);});}
 let visitor=safeGet(VISITOR_KEY);if(!visitor){visitor=uuid();safeSet(VISITOR_KEY,visitor);}
 function stored(){try{const v=JSON.parse(safeGet(TOKEN_KEY)||"null");if(v&&v.expiresAt>Date.now())return v;}catch(_){}return memoryToken&&memoryToken.expiresAt>Date.now()?memoryToken:null;}
 async function capture(){
  const code=new URLSearchParams(location.search).get("ref");if(!code)return;
  const client=window.supabase?.createClient?.(URL,KEY);if(!client)return;
  try{
   const {data,error}=await client.functions.invoke("record-referral-click",{body:{referral_code:code,visitor_key:visitor}});
   if(error||!data?.token)return;
   if(!stored()){
    memoryToken={token:data.token,expiresAt:Date.now()+30*86400000};
    safeSet(TOKEN_KEY,JSON.stringify(memoryToken));
   }
   const welcome=document.createElement("div");
   welcome.setAttribute("role","status");
   welcome.style.cssText="position:relative;z-index:20;margin:10px auto;max-width:1100px;padding:12px 16px;border:1px solid #cfe2d4;border-radius:12px;background:#eef7f0;color:#174b35;font:14px/1.8 Tahoma,Arial,sans-serif;text-align:center";
   welcome.textContent="أهلًا بأعضاء "+(data.group_name||"مجتمعكم")+" 🌿 خدمات واحتياجات منطقتكم تقدروا تتابعوها وتطلبوها من معارف.";
   document.body.prepend(welcome);
   window.dispatchEvent(new CustomEvent("maaref:referral-captured",{detail:{groupName:data.group_name||""}}));
  }catch(e){console.warn("Maaref referral capture unavailable:",e);}
 }
 window.MaarefReferrals={
  signupMetadata(kind){const v=stored();return v?{maaref_referral_token:v.token,maaref_signup_type:kind}:{maaref_signup_type:kind};},
  clear(){memoryToken=null;safeRemove(TOKEN_KEY);}
 };
 if(document.readyState==="loading")document.addEventListener("DOMContentLoaded",capture,{once:true});else capture();
})();
