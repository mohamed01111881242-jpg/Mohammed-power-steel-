/* Maaref sports league shared demo store.
   Browser-local only: same-origin pages share localStorage; no server/database writes. */
(function(){
  const KEY='maaref_sports_league_demo_v1';
  const seed=()=>({
    applications:[
      {id:'app-1',name:'أحمد سامح',position:'وسط',experience:'3 سنوات',message:'متاح لكل مواعيد الدوري',contact:'بيانات تواصل تجريبية',status:'new',teamId:'falcons',createdAt:new Date().toISOString()},
      {id:'app-2',name:'محمود علي',position:'حارس مرمى',experience:'سنتان',message:'ألعب حارسًا وأشارك بانتظام',contact:'بيانات تواصل تجريبية',status:'new',teamId:'falcons',createdAt:new Date().toISOString()},
      {id:'app-3',name:'يوسف إبراهيم',position:'دفاع',experience:'5 سنوات',message:'أفضل مركز قلب دفاع',contact:'بيانات تواصل تجريبية',status:'new',teamId:'falcons',createdAt:new Date().toISOString()}
    ],
    teams:[{id:'falcons',name:'الصقور',league:'دوري جرين سبورت الشتوي',captain:'مروان علي',capacity:6,roster:[
      {name:'كريم حسن',position:'حارس مرمى',role:'أساسي'},
      {name:'عمر خالد',position:'دفاع',role:'أساسي'},
      {name:'زياد أحمد',position:'وسط',role:'أساسي'},
      {name:'مروان علي',position:'هجوم',role:'قائد الفريق'}
    ],recruitment:null}]
  });
  function read(){
    try{const raw=localStorage.getItem(KEY);if(!raw){const s=seed();localStorage.setItem(KEY,JSON.stringify(s));return s;}const s=JSON.parse(raw);if(!s||!Array.isArray(s.applications)||!Array.isArray(s.teams))throw 0;return s;}
    catch(e){const s=seed();try{localStorage.setItem(KEY,JSON.stringify(s));}catch(_){}return s;}
  }
  function write(s){localStorage.setItem(KEY,JSON.stringify(s));window.dispatchEvent(new CustomEvent('maaref-sports-demo-change',{detail:s}));return s;}
  function team(s,id='falcons'){return s.teams.find(t=>t.id===id)||s.teams[0];}
  window.MaarefSportsDemo={
    key:KEY,read,
    reset(){return write(seed());},
    applications(){return read().applications;},
    team(id){return team(read(),id);},
    calculateAge(dateOfBirth,asOf=new Date()){
      if(!dateOfBirth)return null;const d=new Date(dateOfBirth+'T00:00:00');if(Number.isNaN(d.getTime())||d>asOf)return null;let age=asOf.getFullYear()-d.getFullYear();const m=asOf.getMonth()-d.getMonth();if(m<0||(m===0&&asOf.getDate()<d.getDate()))age--;return age;
    },
    ageBand(dateOfBirth){const age=this.calculateAge(dateOfBirth);return age===null?'غير محدد':age<17?'تحت 17 سنة':'17 سنة فأكثر';},
    scoutCandidates(){
      return read().applications.filter(a=>this.calculateAge(a.dateOfBirth)!==null&&this.calculateAge(a.dateOfBirth)<17&&a.scoutingConsent===true).map(a=>({
        id:a.id,name:a.name,ageBand:this.ageBand(a.dateOfBirth),position:a.position,
        experience:a.experience||'لم يحدد',teamName:(team(read(),a.teamId)||{}).name||'غير مرتبط بفريق',
        league:(team(read(),a.teamId)||{}).league||'غير محدد',applicationStatus:a.status
      }));
    },
    scoutingRecords(){return read().scoutingRecords||[];},
    saveScoutingEvaluation(id,data){
      const s=read(),a=s.applications.find(x=>x.id===id);
      if(!a||this.calculateAge(a.dateOfBirth)===null||this.calculateAge(a.dateOfBirth)>=17||a.scoutingConsent!==true)return {ok:false,message:'هذا الملف غير مؤهل للعرض على الكشافين أو تم سحب الموافقة.'};
      s.scoutingRecords=s.scoutingRecords||[];
      const record={id:'scout-'+Date.now()+'-'+Math.random().toString(36).slice(2,7),applicationId:id,scoutLabel:String(data.scoutLabel||'كشاف تجريبي').slice(0,80),score:Math.max(1,Math.min(5,Number(data.score)||1)),strengths:String(data.strengths||'').slice(0,1200),technicalNotes:String(data.technicalNotes||'').slice(0,1600),recommendation:data.recommendation||'follow_up',createdAt:new Date().toISOString()};
      s.scoutingRecords.unshift(record);write(s);return {ok:true,record};
    },
    withdrawScoutingConsent(id){
      const s=read(),a=s.applications.find(x=>x.id===id);if(!a)return {ok:false,message:'الطلب غير موجود.'};
      a.scoutingConsent=false;a.scoutingConsentWithdrawnAt=new Date().toISOString();write(s);return {ok:true};
    },
    createApplication(data){
      const s=read();const a={id:'app-'+Date.now()+'-'+Math.random().toString(36).slice(2,7),name:data.name,dateOfBirth:data.dateOfBirth||'',guardianName:data.guardianName||'',guardianContact:data.guardianContact||'',scoutingConsent:!!data.scoutingConsent,position:data.position,experience:data.experience||'لم يحدد',message:data.message||'',contact:data.contact||'',status:'new',teamId:'falcons',createdAt:new Date().toISOString()};
      s.applications.unshift(a);write(s);return a;
    },
    publishRecruitment(data){const s=read(),t=team(s);t.recruitment={...data,open:true,updatedAt:new Date().toISOString()};write(s);return t.recruitment;},
    closeRecruitment(){const s=read(),t=team(s);if(t.recruitment)t.recruitment.open=false;write(s);},
    recommend(id){const s=read(),a=s.applications.find(x=>x.id===id),t=team(s);if(!a||a.status!=='new')return {ok:false,message:'الطلب لم يعد متاحًا للترشيح.'};const recommended=s.applications.filter(x=>x.status==='captain_recommended'&&x.teamId===t.id).length;if(t.roster.length+recommended>=t.capacity)return {ok:false,message:'اكتمل عدد الأماكن المتاحة بما فيها الترشيحات المعلقة.'};a.status='captain_recommended';a.teamId=t.id;write(s);return {ok:true};},
    declineByCaptain(id){const s=read(),a=s.applications.find(x=>x.id===id);if(!a)return false;a.status='captain_declined';write(s);return true;},
    organizerApprove(id){const s=read(),a=s.applications.find(x=>x.id===id),t=team(s,a&&a.teamId);if(!a||a.status!=='captain_recommended')return {ok:false,message:'لا يوجد ترشيح بانتظار الاعتماد.'};if(!t||t.roster.length>=t.capacity)return {ok:false,message:'لا يوجد مكان شاغر في الفريق.'};if(s.applications.some(x=>x.id!==id&&x.name===a.name&&x.status==='active'))return {ok:false,message:'هذا اللاعب عضو بالفعل في فريق بالدوري.'};a.status='awaiting_player';a.organizerApprovedAt=new Date().toISOString();write(s);return {ok:true};},
    waitlist(id){const s=read(),a=s.applications.find(x=>x.id===id);if(!a)return false;a.status='waitlist';write(s);return true;},
    declineByOrganizer(id){const s=read(),a=s.applications.find(x=>x.id===id);if(!a)return false;a.status='organizer_declined';write(s);return true;},
    accept(id){const s=read(),a=s.applications.find(x=>x.id===id),t=team(s,a&&a.teamId);if(!a||a.status!=='awaiting_player')return {ok:false,message:'لا يوجد عرض انضمام بانتظار تأكيدك.'};if(!t||t.roster.length>=t.capacity)return {ok:false,message:'اكتمل الفريق قبل تأكيد الانضمام. تواصل مع المنظم.'};if(s.applications.some(x=>x.id!==id&&x.name===a.name&&x.status==='active'))return {ok:false,message:'أنت مسجل بالفعل في فريق بهذا الدوري.'};a.status='active';a.acceptedAt=new Date().toISOString();t.roster.push({name:a.name,position:a.position,role:'لاعب جديد'});write(s);return {ok:true};},
    playerApplications(name){return read().applications.filter(a=>a.name===name);},
    statusLabel(status){return ({new:'طلب جديد',captain_recommended:'مرشح للمنظم',captain_declined:'مرفوض من القائد',awaiting_player:'موافقة المنظم — بانتظار تأكيدك',active:'عضو معتمد',waitlist:'قائمة انتظار',organizer_declined:'مرفوض من المنظم'})[status]||status;}
  };
  window.addEventListener('storage',e=>{if(e.key===KEY)window.dispatchEvent(new CustomEvent('maaref-sports-demo-change',{detail:read()}));});
})();