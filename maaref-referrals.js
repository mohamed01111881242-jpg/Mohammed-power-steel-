(function(){
 const URL="https://llkxjglbxxsrhagjfhqx.supabase.co",KEY="sb_publishable_Z4CXAYTHYLxM5jHWC42blQ_vMIJYqAY";
 const TOKEN_KEY="maaref_referral_token_v1",VISITOR_KEY="maaref_referral_visitor_v1";
 function uuid(){return crypto.randomUUID?crypto.randomUUID():"xxxxxxxx-xxxx-4xxx-yxxx-xxxxxxxxxxxx".replace(/[xy]/g,c=>{const r=Math.random()*16|0;return(c==="x"?r:(r&3|8)).toString(16);});}
 let visitor=localStorage.getItem(VISITOR_KEY);if(!visitor){visitor=uuid();localStorage.setItem(VISITOR_KEY,visitor);}
 function stored(){try{const v=JSON.parse(localStorage.getItem(TOKEN_KEY)||"null");return v&&v.expiresAt>Date.now()?v:null;}catch{return null;}}
 async function capture(){const code=new URLSearchParams(location.search).get("ref");if(!code)return;const client=window.supabase?.createClient?.(URL,KEY);if(!client)return;
  try{const {data,error}=await client.functions.invoke("record-referral-click",{body:{referral_code:code,visitor_key:visitor}});if(error||!data?.token)return;
   if(!stored())localStorage.setItem(TOKEN_KEY,JSON.stringify({token:data.token,expiresAt:Date.now()+30*86400000}));
   window.dispatchEvent(new CustomEvent("maaref:referral-captured",{detail:{groupName:data.group_name||""}}));
  }catch(e){console.warn("Maaref referral capture unavailable:",e);}
 }
 window.MaarefReferrals={signupMetadata(kind){const v=stored();return v?{maaref_referral_token:v.token,maaref_signup_type:kind}:{maaref_signup_type:kind};},clear(){localStorage.removeItem(TOKEN_KEY);}};
 if(document.readyState==="loading")document.addEventListener("DOMContentLoaded",capture,{once:true});else capture();
})();