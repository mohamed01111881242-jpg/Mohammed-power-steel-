// Customer dashboard: private requests, received offers and post-completion reviews.
document.addEventListener('DOMContentLoaded', function () {
  if (!db) return;
  var workspace = document.getElementById('customerWorkspace');
  var host = document.getElementById('customerRequests');
  var status = document.getElementById('customerWorkspaceStatus');
  function escCustomer(v) { return String(v == null ? '' : v).replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;').replace(/\"/g, '&quot;').replace(/'/g, '&#39;'); }
  function phoneDigits(v) { return String(v || '').replace(/\D/g, ''); }
  function renderAgreementSummary(agreement) {
    var terms = agreement && agreement.final_terms;
    if (typeof terms === 'string') { try { terms = JSON.parse(terms); } catch (_) { terms = { scope: terms }; } }
    terms = terms && typeof terms === 'object' ? terms : {};
    var fields = [
      ['السعر النهائي', terms.price_egp != null ? Number(terms.price_egp).toLocaleString('ar-EG') + ' جنيه' : 'غير محدد'],
      ['المواصفات ونطاق العمل', terms.scope || 'غير محدد'],
      ['مدة التنفيذ', terms.execution_days != null ? Number(terms.execution_days).toLocaleString('ar-EG') + ' يوم' : 'حسب الاتفاق'],
      ['الضمان', terms.warranty || 'غير محدد'],
      ['طريقة ومواعيد الدفع', terms.payment_terms || 'غير محددة']
    ];
    var labels = { proposed: 'بانتظار مراجعة الطرف الآخر', partially_approved: 'وافق طرف واحد — ننتظر الطرف الآخر', pending: 'بانتظار الموافقة', agreed: 'اتفاق نهائي بموافقة الطرفين', rejected: 'تم رفض الشروط', cancelled: 'تم إلغاء الاتفاق' };
    var statusLabel = labels[agreement.status] || 'حالة الاتفاق: ' + String(agreement.status || 'غير محددة');
    var timeline = [
      ['تم إرسال الاتفاق', agreement.created_at],
      ['موافقة العميل', agreement.customer_approved_at],
      ['موافقة مقدم الخدمة', agreement.provider_approved_at],
      ['اكتملت موافقة الطرفين', agreement.agreed_at]
    ];
    var timelineHtml = '<div style="margin-top:12px"><strong>سجل الموافقات</strong><ul style="margin:8px 0;padding-inline-start:20px">' + timeline.map(function(event) {
      var when = event[1] ? new Date(event[1]).toLocaleString('ar-EG') : 'لم تُسجل بعد';
      return '<li style="margin:5px 0"><span>' + escCustomer(event[0]) + '</span> <small class="muted">— ' + escCustomer(when) + '</small></li>';
    }).join('') + '</ul></div>';
    return '<section class="notice" style="margin:10px 0;padding:12px"><strong>ملخص الاتفاق</strong><span class="pill">' + escCustomer(statusLabel) + '</span><dl style="display:grid;grid-template-columns:minmax(105px,.7fr) minmax(0,1.5fr);gap:8px;margin:10px 0">' + fields.map(function(field) { return '<dt class="muted">' + escCustomer(field[0]) + '</dt><dd style="margin:0;overflow-wrap:anywhere">' + escCustomer(field[1]) + '</dd>'; }).join('') + '</dl>' + timelineHtml + '<small class="muted">لا يصبح الاتفاق نهائيًا إلا بعد تسجيل موافقة الطرفين داخل المنصة.</small></section>';
  }
  async function loadWorkspace() {
    if (!user) { workspace.classList.add('hidden'); return; }
    workspace.classList.remove('hidden'); status.textContent = 'جارٍ تحميل طلباتك والعروض...';
    var mr = await db.from('memberships').select('organization_id,organizations!inner(account_type)').eq('user_id', user.id).eq('organizations.account_type', 'customer');
    if (mr.error) { status.textContent = 'تعذر تحميل حساب العميل: ' + mr.error.message; return; }
    var orgIds = (mr.data || []).map(function(x){ return x.organization_id; });
    if (!orgIds.length) { host.innerHTML = '<div class=\"empty\">لم تنشر طلبات بعد. أول طلب تنشره سيظهر هنا.</div>'; status.textContent = ''; return; }
    var rr = await db.from('service_requests').select('id,parent_request_id,title,request_type,details,city,status,created_at').in('organization_id', orgIds).order('created_at', {ascending:false});
    if (rr.error) { status.textContent = 'تعذر تحميل الطلبات: ' + rr.error.message; return; }
    var allRequests = rr.data || [];
    var projectParentIds = new Set(allRequests.filter(function(r){ return String(r.details || '').startsWith('MAAREF_PROJECT_V1\n'); }).map(function(r){ return r.id; }));
    // Hide project containers and their stages, but keep other linked child requests
    // (for example a restaurant order's separate delivery request) in the customer history.
    var reqs = allRequests.filter(function(r){ return !projectParentIds.has(r.id) && !projectParentIds.has(r.parent_request_id); });
    if (!reqs.length) { host.innerHTML = '<div class=\"empty\">لم تنشر طلبات بعد. ابدأ بنشر أول طلب.</div>'; status.textContent = ''; return; }
    var ids = reqs.map(function(x){ return x.id; });
    var timelineResult = await db.from('service_request_timeline').select('id,request_id,event_type,old_status,new_status,event_details,created_at').in('request_id', ids).order('created_at', {ascending:true});
    var timelineRows = timelineResult.error ? [] : (timelineResult.data || []);
    var ofr = await db.from('offers').select('id,request_id,provider_organization_id,price,details,estimated_days,status,created_at,provider:organizations!offers_provider_organization_id_fkey(name,phone,whatsapp_phone)').in('request_id', ids).order('created_at', {ascending:false});
    var rev = await db.from('provider_reviews').select('request_id').eq('reviewer_user_id', user.id);
    if (ofr.error) { status.textContent = 'تعذر تحميل العروض: ' + ofr.error.message; return; }
    var providerIds=Array.from(new Set((ofr.data||[]).map(function(x){return x.provider_organization_id;}).filter(Boolean)));
    var providerReviewResult=providerIds.length?await db.from('provider_reviews').select('provider_organization_id,rating').in('provider_organization_id',providerIds).eq('is_approved',true):{data:[],error:null};
    var providerReviewStats={};
    if(!providerReviewResult.error){
      (providerReviewResult.data||[]).forEach(function(review){
        var key=review.provider_organization_id;
        if(!providerReviewStats[key])providerReviewStats[key]={sum:0,count:0};
        providerReviewStats[key].sum+=Number(review.rating)||0;
        providerReviewStats[key].count++;
      });
    }
    var offerIds=(ofr.data||[]).map(function(x){return x.id;});
    var sessionResult=offerIds.length?await db.from('negotiation_sessions').select('id,offer_id,status').in('offer_id',offerIds):{data:[],error:null};
    var sessions=sessionResult.data||[];var sessionIds=sessions.map(function(x){return x.id;});
    var messageResult=sessionIds.length?await db.from('negotiation_messages').select('id,session_id,sender_type,audience,body,created_at').in('session_id',sessionIds).or('audience.eq.both,audience.eq.customer_only,sender_user_id.eq.'+user.id).order('created_at',{ascending:true}):{data:[],error:null};
    var agreementResult=sessionIds.length?await db.from('deal_agreements').select('id,session_id,final_terms,status,created_at,customer_approved_at,provider_approved_at,agreed_at').in('session_id',sessionIds):{data:[],error:null};
    var reviewed = new Set((rev.data || []).map(function(x){ return x.request_id; }));
    host.innerHTML = reqs.map(function(r){
      var list = (ofr.data || []).filter(function(o){ return o.request_id === r.id; });
      var label = ({open:'بانتظار العروض',in_progress:'جاري التنفيذ',completed:'مكتمل',cancelled:'ملغي',draft:'مسودة'})[r.status] || r.status;
      var kindLabel = ({food_order:'عرض المطعم / الوجبة',delivery:'عرض شركة التوصيل',execution:'تنفيذ شغل / صيانة',manufacturing:'تصنيع منتج',contracting:'مقاولة',materials:'توريد خامات',worker:'طلب صنايعي',product:'شراء منتج'})[r.request_type] || r.request_type;
      var requestEvents = timelineRows.filter(function(ev){ return ev.request_id === r.id; });
      var eventLabels = {
        request_created:'تم إنشاء الطلب',status_changed:'تغيرت حالة الطلب',
        offer_submitted:'تم استلام عرض سعر جديد',offer_status_changed:'تم تحديث حالة عرض السعر',
        agreement_created:'تم إرسال الاتفاق النهائي',agreement_updated:'تحديث موافقات الاتفاق',
        delivery_company_notified:'تم إرسال طلب التوصيل لشركة تغطي المسار',
        delivery_company_response:'تحديث رد شركة التوصيل',delivery_route_recorded:'تم تسجيل مسار التوصيل'
      };
      var timelineHtml = requestEvents.length ? '<div class="notice" style="margin:10px 0;padding:10px"><strong>السجل الزمني للطلب</strong><ol style="margin:8px 0;padding-inline-start:22px">' + requestEvents.map(function(ev){
        var detail = ev.event_details || {};
        var label = eventLabels[ev.event_type] || 'تحديث على الطلب';
        var extra = '';
        if(ev.event_type === 'status_changed' || ev.event_type === 'offer_status_changed') extra = (ev.old_status || '—') + ' ← ' + (ev.new_status || '—');
        if(ev.event_type === 'offer_submitted' && detail.price != null) extra = 'السعر المعروض: ' + Number(detail.price).toLocaleString('ar-EG') + ' جنيه';
        if(ev.event_type === 'agreement_updated') extra = 'موافقة العميل: ' + (detail.customer_approved?'نعم':'لا') + ' · موافقة مقدم الخدمة: ' + (detail.provider_approved?'نعم':'لا');
        if(ev.event_type === 'delivery_route_recorded') extra = (detail.dropoff_city ? 'مدينة الوصول: '+detail.dropoff_city : '') + (detail.quoted_delivery_fee_egp != null ? ' · التعريفة: '+Number(detail.quoted_delivery_fee_egp).toLocaleString('ar-EG')+' جنيه' : '');
        if(ev.event_type === 'delivery_company_response') extra = 'حالة الإسناد: ' + (ev.new_status || 'تم التحديث');
        return '<li style="margin:6px 0"><span>' + escCustomer(label) + '</span>' + (extra ? '<small class="muted" style="display:block">' + escCustomer(extra) + '</small>' : '') + '<small class="muted" style="display:block">' + escCustomer(new Date(ev.created_at).toLocaleString('ar-EG')) + '</small></li>';
      }).join('') + '</ol></div>' : '';
      var offerSummary = '';
      var comparableOffers = list.filter(function(o){ return o.status === 'submitted' || o.status === 'accepted'; });
      var pricedOffers = comparableOffers.filter(function(o){ return o.price != null && o.price !== '' && Number.isFinite(Number(o.price)) && Number(o.price) > 0; });
      var timedOffers = comparableOffers.filter(function(o){ return o.estimated_days != null && o.estimated_days !== '' && Number.isFinite(Number(o.estimated_days)) && Number(o.estimated_days) > 0; });
      var summaryParts = [];
      if (pricedOffers.length) {
        var cheapest = pricedOffers.reduce(function(best, o){ return Number(o.price) < Number(best.price) ? o : best; });
        summaryParts.push('<span class="pill">أقل سعر: ' + escCustomer(Number(cheapest.price).toLocaleString('ar-EG')) + ' جنيه</span>');
      }
      if (timedOffers.length) {
        var quickest = timedOffers.reduce(function(best, o){ return Number(o.estimated_days) < Number(best.estimated_days) ? o : best; });
        summaryParts.push('<span class="pill">أسرع تنفيذ: ' + escCustomer(Number(quickest.estimated_days).toLocaleString('ar-EG')) + ' يوم</span>');
      }
      if (summaryParts.length) offerSummary = '<div class="notice" style="margin:10px 0;padding:10px"><strong>مقارنة سريعة للعروض</strong><div style="display:flex;gap:8px;flex-wrap:wrap;margin-top:7px">' + summaryParts.join('') + '</div><small class="muted">قارن السعر والمدة والتفاصيل قبل اختيار العرض.</small></div>';
      var offerHtml = list.length ? list.map(function(o){
        var provider = o.provider || {};
        var reviewStats=providerReviewStats[o.provider_organization_id];
        var providerTrustHtml=reviewStats&&reviewStats.count?'<p class="muted" style="margin:4px 0;color:var(--accent,#16865b)">★ '+escCustomer((reviewStats.sum/reviewStats.count).toLocaleString('ar-EG',{minimumFractionDigits:1,maximumFractionDigits:1}))+'/5 · '+escCustomer(reviewStats.count.toLocaleString('ar-EG'))+' تقييم معتمد</p>':'';

        var session=(sessions||[]).find(function(x){return x.offer_id===o.id;});
        var thread=session?(messageResult.data||[]).filter(function(x){return x.session_id===session.id;}):[];
        var agreement=session?(agreementResult.data||[]).find(function(x){return x.session_id===session.id;}):null;
        var negotiation= session ? '<div class=\"notice\"><strong>المفاوض الذكي</strong><p class=\"muted\">'+(thread.length?thread.map(function(m){return '<p><b>'+({customer:'العميل',provider:'مقدم الخدمة',ai:'المفاوض الذكي',system:'النظام'}[m.sender_type]||'رسالة')+':</b> '+escCustomer(m.body)+'</p>';}).join(''):'ابدأ التفاوض على السعر والمواصفات والمدة.')+'</p>'+(agreement?renderAgreementSummary(agreement)+(agreement.status!=='agreed'&&agreement.status!=='rejected'?'<button type=\"button\" class=\"light\" data-approve-agreement=\"'+escCustomer(agreement.id)+'\">أوافق على الشروط النهائية</button>':''):'')+(!agreement&&o.status==='accepted'?'<button type=\"button\" class=\"light\" data-propose-agreement=\"'+escCustomer(session.id)+'\">إعداد الاتفاق النهائي</button>':'')+(session.status!=='agreed'&&session.status!=='cancelled'?'<form data-negotiation-form=\"'+escCustomer(session.id)+'\"><input name=\"message\" required maxlength=\"4000\" placeholder=\"اكتب للمفاوض الذكي...\"><label class=\"muted\"><input type=\"checkbox\" name=\"share_with_other_party\" value=\"true\"> أسمح بمشاركة هذه الرسالة مع الطرف الآخر</label><button type=\"submit\">إرسال</button></form>':'')+'</div>' : '';
        var contact = provider.whatsapp_phone || provider.phone;
        var link = contact ? '<a target=\"_blank\" rel=\"noopener\" href=\"https://wa.me/' + phoneDigits(contact) + '\">تواصل واتساب</a>' : '';
        var accept = o.status === 'submitted' && r.status === 'open' ? '<button type=\"button\" class=\"light\" data-accept-offer=\"' + escCustomer(o.id) + '\">اقبل العرض</button>' : '';
        return '<div class=\"card\" style=\"margin:8px 0\"><strong>' + escCustomer(provider.name || 'مقدم خدمة') + '</strong>' + providerTrustHtml + '<p>' + escCustomer(o.price == null ? 'السعر غير محدد' : o.price) + ' جنيه · ' + (o.estimated_days ? escCustomer(o.estimated_days) + ' يوم' : 'المدة حسب الاتفاق') + '</p><p class=\"muted\">' + escCustomer(o.details) + '</p><span class=\"pill\">' + ({submitted:'عرض جديد',accepted:'عرض مقبول',rejected:'مرفوض',withdrawn:'مسحوب'}[o.status] || escCustomer(o.status)) + '</span> ' + link + ' ' + accept + negotiation + '</div>';
      }).join('') : '<p class=\"muted\">لسه مفيش عروض على الطلب ده.</p>';
      var progressSteps = ['تم نشر الطلب','استقبال العروض','جاري التنفيذ','تم الإنجاز'];
      var progressIndex = ({open:1,in_progress:2,completed:3})[r.status];
      var progressHtml = '';
      if (r.status === 'cancelled') {
        progressHtml = '<div class="notice" style="margin:10px 0;padding:12px;border-inline-start:4px solid #dc6b6b"><strong>تم إلغاء الطلب</strong><p class="muted">هذا الطلب متوقف حاليًا، ولن يتم احتساب مراحل تنفيذ غير مسجلة.</p></div>';
      } else if (progressIndex != null) {
        progressHtml = '<div class="notice" style="margin:10px 0;padding:12px"><strong>متابعة حالة الطلب</strong><div style="display:grid;grid-template-columns:repeat(4,minmax(0,1fr));gap:5px;margin:12px 0">' + progressSteps.map(function(step,i){ var done=i<=progressIndex; var current=i===progressIndex; return '<div style="text-align:center;min-width:0"><div style="height:6px;border-radius:8px;background:'+(done?'#16865b':'#d8dde5')+';margin-bottom:7px"></div><small style="font-size:11px;line-height:1.4;color:'+(current?'var(--text,#16865b)':'var(--muted,#777)')+';font-weight:'+(current?'700':'400')+'">'+step+'</small></div>'; }).join('') + '</div><small class="muted">يعرض هذا المسار مراحل عامة، ويظهر السجل الزمني المسجل أسفله عند توفر أحداث.</small></div>';
      }
      var complete = r.status === 'in_progress' ? '<button type=\"button\" class=\"light\" data-complete-request=\"' + escCustomer(r.id) + '\">تأكيد إتمام الخدمة</button>' : '';
      var accepted = list.filter(function(o){ return o.status === 'accepted'; });
      var review = r.status === 'completed' && !reviewed.has(r.id) ? accepted.map(function(o){ return '<form class=\"formgrid\" data-review-form=\"' + escCustomer(r.id) + '\" data-provider=\"' + escCustomer(o.provider_organization_id) + '\"><div class=\"field\"><label>تقييم مقدم الخدمة</label><select name=\"rating\" required><option value=\"\">اختر النجوم</option><option value=\"5\">★★★★★ ممتاز</option><option value=\"4\">★★★★ جيد جدًا</option><option value=\"3\">★★★ جيد</option><option value=\"2\">★★ مقبول</option><option value=\"1\">★ يحتاج تحسين</option></select></div><div class=\"field\"><label>اكتب تجربتك</label><input name=\"review_text\" maxlength=\"1200\" placeholder=\"رأيك يساعد العملاء الآخرين\"></div><div class=\"field full\"><button type=\"submit\">إرسال التقييم للمراجعة</button></div></form>'; }).join('') : '';
      return '<article class=\"card\" style=\"margin:12px 0\"><div style=\"display:flex;justify-content:space-between;gap:10px;flex-wrap:wrap\"><strong>' + escCustomer(r.title || kindLabel) + '</strong><span class=\"pill\">' + escCustomer(kindLabel) + ' · ' + label + '</span></div><p>' + escCustomer(r.details) + '</p><p class=\"muted\">📍 ' + escCustomer(r.city || '') + ' · ' + new Date(r.created_at).toLocaleDateString('ar-EG') + '</p>' + progressHtml + timelineHtml + '<div>' + offerSummary + offerHtml + '</div>' + complete + review + '</article>';
    }).join('');
    status.textContent = 'تم تحميل ' + reqs.length + ' طلبات.';
  }
  async function actionClick(e) {
    var accept = e.target.closest('[data-accept-offer]');
    if (accept) { if(!confirm('هل تريد قبول عرض مقدم الخدمة؟ قبول العرض يبدأ إجراءات الاتفاق، ولا يُعد اتفاقًا نهائيًا قبل مراجعة الشروط وموافقة الطرفين.'))return; accept.disabled = true; var a = await db.rpc('respond_to_offer', {p_offer_id:accept.dataset.acceptOffer,p_decision:'accepted'}); if (a.error) { alert('تعذر قبول العرض: ' + a.error.message); accept.disabled = false; return; } await loadWorkspace(); return; }
    var propose = e.target.closest('[data-propose-agreement]');
    if (propose) { var price=prompt('السعر النهائي المتفق عليه بالجنيه:'); if(price===null)return; var amount=Number(price); if(!Number.isFinite(amount)||amount<=0){alert('اكتب سعرًا صحيحًا أكبر من صفر.');return;} var scope=prompt('وصف الخدمة والخامات والمواصفات المتفق عليها:'); if(!scope||!scope.trim())return; var days=prompt('مدة التنفيذ بالأيام (اختياري):',''); if(days===null)return; var warranty=prompt('الضمان (اكتب لا يوجد إذا لم يوجد):',''); if(warranty===null)return; var payment=prompt('طريقة ومواعيد الدفع:',''); if(payment===null)return; var executionDays=days.trim()?Number(days):null; if(executionDays!==null&&(!Number.isInteger(executionDays)||executionDays<1||executionDays>3650)){alert('مدة التنفيذ يجب أن تكون عددًا صحيحًا من يوم إلى 3650 يومًا، أو اتركها فارغة.');return;} if(!payment.trim()){alert('اكتب طريقة ومواعيد الدفع بوضوح قبل إرسال الاتفاق.');return;} var terms={price_egp:amount,scope:scope.trim(),execution_days:executionDays,warranty:warranty.trim(),payment_terms:payment.trim()}; var created=await db.rpc('propose_negotiated_agreement',{p_session_id:propose.dataset.proposeAgreement,p_final_terms:terms}); if(created.error){alert('تعذر إنشاء الاتفاق: '+created.error.message);return;} alert('تم إرسال الشروط للطرف الآخر للمراجعة والموافقة.'); await loadWorkspace(); return; }
    var approve = e.target.closest('[data-approve-agreement]');
    if (approve) { if (!confirm('هل توافق على جميع الشروط النهائية؟ لا يكتمل الاتفاق إلا بموافقة الطرف الآخر أيضًا.')) return; var ap=await db.rpc('approve_negotiated_agreement',{p_agreement_id:approve.dataset.approveAgreement}); if(ap.error){alert('تعذر تسجيل الموافقة: '+ap.error.message);return;} alert(ap.data==='agreed'?'تم الاتفاق النهائي بموافقة الطرفين.':'تم تسجيل موافقتك وننتظر الطرف الآخر.'); await loadWorkspace(); return; }
    var complete = e.target.closest('[data-complete-request]');
    if (complete) { if (!confirm('هل انتهت الخدمة بالفعل؟ سيتم فتح التقييم بعد التأكيد.')) return; var c = await db.rpc('complete_service_request', {p_request_id:complete.dataset.completeRequest}); if (c.error) { alert('تعذر إكمال الطلب: ' + c.error.message); return; } await loadWorkspace(); }
  }
  async function submitNegotiation(e) {
    var form=e.target.closest('[data-negotiation-form]'); if(!form)return; e.preventDefault();
    var formValues=new FormData(form); var message=String(formValues.get('message')||'').trim(); var share=formValues.get('share_with_other_party')==='true'; var button=form.querySelector('button');
    if(!message){alert('اكتب رسالتك قبل الإرسال.');form.querySelector('[name="message"]')?.focus();return;} if(message.length>4000){alert('الرسالة أطول من الحد المسموح (4000 حرف).');return;} if(button.disabled)return;
    button.disabled=true; button.textContent='المفاوض يراجع...';
    var result=await db.functions.invoke('ai-negotiator',{body:{session_id:form.dataset.negotiationForm,message:message,share_with_other_party:share}});
    if(result.error){alert('المفاوض الذكي غير متاح حاليًا: '+result.error.message);button.disabled=false;button.textContent='إرسال';return;}
    await loadWorkspace();
  }
  async function submitReview(e) {
    var form = e.target.closest('[data-review-form]'); if (!form) return; e.preventDefault();
    var d = new FormData(form); var result = await db.from('provider_reviews').insert({request_id:form.dataset.reviewForm,provider_organization_id:form.dataset.provider,reviewer_user_id:user.id,rating:Number(d.get('rating')),review_text:String(d.get('review_text') || '').trim(),is_approved:false});
    if (result.error) { alert('لم يتم إرسال التقييم: ' + result.error.message); return; }
    alert('وصل تقييمك لإدارة المنصة للمراجعة قبل نشره. شكرًا لمساعدتنا في بناء الثقة.'); await loadWorkspace();
  }
  document.getElementById('refreshCustomerWorkspace').addEventListener('click', loadWorkspace);
  host.addEventListener('click', actionClick); host.addEventListener('submit', submitReview); host.addEventListener('submit', submitNegotiation);
  document.getElementById('requestForm').addEventListener('submit', function(){ window.setTimeout(loadWorkspace, 1800); });
  db.auth.onAuthStateChange(function(event, session){ user = session && session.user ? session.user : null; if (user) loadWorkspace(); else workspace.classList.add('hidden'); });
  db.auth.getSession().then(function(result){ user = result.data.session ? result.data.session.user : null; if (user) loadWorkspace(); });
});
