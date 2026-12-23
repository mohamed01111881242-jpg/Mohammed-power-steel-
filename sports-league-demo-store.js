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
      const s=read(),active=(s.scoutApplications||[]).find(x=>x.id===s.activeScoutId&&x.status==='approved');
      if(!active)return [];
      return s.applications.filter(a=>this.calculateAge(a.dateOfBirth)!==null&&this.calculateAge(a.dateOfBirth)<17&&a.scoutingConsent===true).map(a=>({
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
    submitScoutApplication(data){
      const s=read();s.scoutApplications=s.scoutApplications||[];
      const row={id:'scout-app-'+Date.now()+'-'+Math.random().toString(36).slice(2,6),name:String(data.name||'').trim().slice(0,100),organization:String(data.organization||'').trim().slice(0,120),region:String(data.region||'').trim().slice(0,100),sport:String(data.sport||'كرة القدم').slice(0,60),experience:String(data.experience||'').slice(0,500),status:'pending_review',createdAt:new Date().toISOString()};
      if(!row.name||!row.organization||!row.region)return {ok:false,message:'أكمل الاسم والجهة والمنطقة.'};
      s.scoutApplications.unshift(row);write(s);return {ok:true,row};
    },
    scoutApplications(){return read().scoutApplications||[];},
    reviewScoutApplication(id,decision,reviewer='منظم معارف'){
      const s=read(),row=(s.scoutApplications||[]).find(x=>x.id===id);if(!row||row.status!=='pending_review')return {ok:false,message:'الطلب غير موجود أو تمت مراجعته.'};
      if(!['approved','rejected','suspended'].includes(decision))return {ok:false,message:'حالة غير مسموحة.'};
      row.status=decision;row.reviewedAt=new Date().toISOString();row.reviewedBy=String(reviewer).slice(0,100);
      s.scoutAudit=s.scoutAudit||[];s.scoutAudit.unshift({type:'scout_'+decision,scoutApplicationId:id,reviewer:row.reviewedBy,at:row.reviewedAt});
      write(s);return {ok:true,row};
    },
    approvedScouts(){return (read().scoutApplications||[]).filter(x=>x.status==='approved').map(x=>({id:x.id,name:x.name,organization:x.organization,region:x.region,sport:x.sport}));},
    setActiveScout(id){
      const s=read(),scout=(s.scoutApplications||[]).find(x=>x.id===id&&x.status==='approved');if(!scout)return {ok:false,message:'لا يمكن تفعيل بوابة كشاف غير معتمد.'};
      s.activeScoutId=id;write(s);return {ok:true};
    },
    activeScout(){const s=read(),x=(s.scoutApplications||[]).find(a=>a.id===s.activeScoutId&&a.status==='approved');return x?{id:x.id,name:x.name,organization:x.organization,region:x.region,sport:x.sport}:null;},
    createTrialRequest(applicationId,scoutId){
      const s=read(),scout=(s.scoutApplications||[]).find(x=>x.id===scoutId&&x.status==='approved');
      const a=s.applications.find(x=>x.id===applicationId);
      if(!scout)return {ok:false,message:'يجب أن يكون الكشاف معتمدًا.'};
      if(!a||this.calculateAge(a.dateOfBirth)===null||this.calculateAge(a.dateOfBirth)>=17||a.scoutingConsent!==true)return {ok:false,message:'اللاعب غير مؤهل أو تم سحب موافقة ولي الأمر.'};
      s.trialRequests=s.trialRequests||[];
      if(s.trialRequests.some(x=>x.applicationId===applicationId&&['pending_guardian','guardian_approved_demo','pending_organizer','scheduled'].includes(x.status)))return {ok:false,message:'يوجد طلب اختبار مفتوح لهذا اللاعب.'};
      const row={id:'trial-'+Date.now()+'-'+Math.random().toString(36).slice(2,6),applicationId,scoutId,scoutName:scout.name,status:'pending_guardian',createdAt:new Date().toISOString(),history:[{status:'pending_guardian',at:new Date().toISOString(),by:scout.name}]};
      s.trialRequests.unshift(row);s.scoutAudit=s.scoutAudit||[];s.scoutAudit.unshift({type:'trial_requested',trialId:row.id,scoutId,at:row.createdAt});write(s);return {ok:true,row};
    },
    trialRequests(){return (read().trialRequests||[]).map(r=>{const a=read().applications.find(x=>x.id===r.applicationId);return {...r,playerLabel:a?a.name:'ملف غير متاح',guardianConsentActive:!!(a&&a.scoutingConsent)};});},
    advanceTrialRequest(id,nextStatus,actor='منظم معارف'){
      const s=read(),r=(s.trialRequests||[]).find(x=>x.id===id);if(!r)return {ok:false,message:'طلب الاختبار غير موجود.'};
      const allowed={pending_guardian:['guardian_approved_demo','cancelled'],guardian_approved_demo:['pending_organizer','cancelled'],pending_organizer:['scheduled','rejected','cancelled'],scheduled:['completed','cancelled']};
      if(!(allowed[r.status]||[]).includes(nextStatus))return {ok:false,message:'لا يمكن الانتقال بهذه الحالة.'};
      const a=s.applications.find(x=>x.id===r.applicationId);if(!a||a.scoutingConsent!==true)return {ok:false,message:'تم سحب الموافقة؛ أوقف الطلب فورًا.'};
      r.status=nextStatus;r.updatedAt=new Date().toISOString();r.history=r.history||[];r.history.push({status:nextStatus,at:r.updatedAt,by:String(actor).slice(0,100)});
      s.scoutAudit=s.scoutAudit||[];s.scoutAudit.unshift({type:'trial_'+nextStatus,trialId:id,actor,at:r.updatedAt});write(s);return {ok:true,row:r};
    },
    withdrawScoutingConsent(id){
      const s=read(),a=s.applications.find(x=>x.id===id);if(!a)return {ok:false,message:'الطلب غير موجود.'};
      a.scoutingConsent=false;a.scoutingConsentWithdrawnAt=new Date().toISOString();
      (s.trialRequests||[]).filter(r=>r.applicationId===id&&!['completed','cancelled','rejected'].includes(r.status)).forEach(r=>{r.status='cancelled';r.updatedAt=new Date().toISOString();r.history=r.history||[];r.history.push({status:'cancelled',at:r.updatedAt,by:'سحب موافقة ولي الأمر'});});
      s.scoutAudit=s.scoutAudit||[];s.scoutAudit.unshift({type:'consent_withdrawn',applicationId:id,at:a.scoutingConsentWithdrawnAt});write(s);return {ok:true};
    },


    teamFeeAccounts(leagueId,teams,feePerTeam){
      const x=read();x.teamFeeAccounts=x.teamFeeAccounts||{};const key=String(leagueId);
      if(!x.teamFeeAccounts[key])x.teamFeeAccounts[key]=teams.map((name,i)=>({teamId:'team-'+(i+1),teamName:String(name),fee:Number(feePerTeam)||0,paid:0,payments:[]}));
      return x.teamFeeAccounts[key].map(t=>({...t,payments:(t.payments||[]).slice()}));
    },
    recordTeamFeePayment(leagueId,teamId,amount,date,method){
      amount=Number(amount);if(!Number.isFinite(amount)||amount<=0)return {ok:false,message:'قيمة الدفعة غير صحيحة.'};
      const x=read(),key=String(leagueId),accounts=x.teamFeeAccounts&&x.teamFeeAccounts[key],team=(accounts||[]).find(t=>t.teamId===teamId);
      if(!team)return {ok:false,message:'الفريق غير موجود في حساب البطولة.'};
      const remaining=Math.max(0,Number(team.fee)-Number(team.paid||0));if(amount>remaining+0.0001)return {ok:false,message:'الدفعة أكبر من المبلغ المتبقي.'};
      const payment={id:'tfp-'+Date.now()+'-'+Math.random().toString(36).slice(2,7),amount,date:String(date||new Date().toISOString().slice(0,10)),method:String(method||'نقدي'),createdAt:new Date().toISOString()};
      team.payments=team.payments||[];team.payments.push(payment);team.paid=Number(team.paid||0)+amount;
      x.tournamentFinance=x.tournamentFinance||{};const rows=x.tournamentFinance[key]||[];
      rows.unshift({id:payment.id,type:'income',category:'رسوم تسجيل الفرق',amount,date:payment.date,party:team.teamName,paymentStatus:'paid',method:payment.method,note:'تحصيل تلقائي من سجل اشتراك الفريق',linkedTeamFee:true,teamId:teamId,createdAt:payment.createdAt});
      x.tournamentFinance[key]=rows;write(x);return {ok:true,payment,team:team};
    },
    teamFeeSummary(leagueId){const rows=this.teamFeeAccounts(leagueId,[],0);return rows.reduce((a,t)=>({fees:a.fees+t.fee,paid:a.paid+t.paid,remaining:a.remaining+Math.max(0,t.fee-t.paid),complete:a.complete+(t.paid>=t.fee?1:0),teams:a.teams+1}),{fees:0,paid:0,remaining:0,complete:0,teams:0});},
    tournamentFinance(leagueId){const x=read();x.tournamentFinance=x.tournamentFinance||{};return (x.tournamentFinance[String(leagueId)]||[]).slice();},
    addTournamentFinance(leagueId,data){const amount=Number(data.amount);if(!Number.isFinite(amount)||amount<=0)return {ok:false,message:'أدخل مبلغًا صحيحًا أكبر من صفر.'};if(!['income','expense'].includes(data.type)||!['paid','due'].includes(data.paymentStatus))return {ok:false,message:'نوع الحركة أو حالة السداد غير صحيحة.'};const x=read();x.tournamentFinance=x.tournamentFinance||{};const rows=x.tournamentFinance[String(leagueId)]||[];const row={id:'tf-'+Date.now()+'-'+Math.random().toString(36).slice(2,7),type:data.type,category:String(data.category||'').slice(0,80),amount,date:String(data.date||''),party:String(data.party||'').slice(0,100),paymentStatus:data.paymentStatus,method:String(data.method||'نقدي'),note:String(data.note||'').slice(0,180),createdAt:new Date().toISOString()};rows.unshift(row);x.tournamentFinance[String(leagueId)]=rows;write(x);return {ok:true,row};},
    deleteTournamentFinance(leagueId,id){const x=read();x.tournamentFinance=x.tournamentFinance||{};x.tournamentFinance[String(leagueId)]=(x.tournamentFinance[String(leagueId)]||[]).filter(r=>r.id!==id);write(x);return true;},
    tournamentFinanceSummary(leagueId){const rows=this.tournamentFinance(leagueId),sum=(type,status)=>rows.filter(r=>r.type===type&&r.paymentStatus===status).reduce((a,r)=>a+Number(r.amount||0),0);const incomePaid=sum('income','paid'),incomeDue=sum('income','due'),expensePaid=sum('expense','paid'),expenseDue=sum('expense','due');return {incomePaid,incomeDue,expensePaid,expenseDue,net:incomePaid-expensePaid,projectedNet:incomePaid+incomeDue-expensePaid-expenseDue,count:rows.length};},
    statusLabel(status){return ({new:'طلب جديد',captain_recommended:'مرشح للمنظم',captain_declined:'مرفوض من القائد',awaiting_player:'موافقة المنظم — بانتظار تأكيدك',active:'عضو معتمد',waitlist:'قائمة انتظار',organizer_declined:'مرفوض من المنظم'})[status]||status;}
  };
  window.addEventListener('storage',e=>{if(e.key===KEY)window.dispatchEvent(new CustomEvent('maaref-sports-demo-change',{detail:read()}));});
})();