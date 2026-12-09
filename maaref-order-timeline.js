(function () {
  'use strict';
  var labels = { draft:'مسودة', open:'بانتظار العروض', in_progress:'جاري التنفيذ', completed:'مكتمل', cancelled:'ملغي' };
  function escapeHtml(value) {
    return String(value == null ? '' : value).replace(/&/g,'&amp;').replace(/</g,'&lt;').replace(/>/g,'&gt;').replace(/"/g,'&quot;').replace(/'/g,'&#39;');
  }
  function render(events) {
    if (!Array.isArray(events) || !events.length) return '';
    var rows = events.map(function(event) {
      var transition = event.from_status
        ? (labels[event.from_status] || event.from_status) + ' ← ' + (labels[event.to_status] || event.to_status)
        : (labels[event.to_status] || event.to_status || 'تم التسجيل');
      var date = event.created_at ? new Date(event.created_at) : null;
      var when = date && !Number.isNaN(date.getTime()) ? date.toLocaleString('ar-EG') : 'وقت غير متاح';
      return '<li style="position:relative;padding:0 0 14px 18px;border-inline-start:2px solid var(--border,#d9dee7);margin-inline-start:5px">' +
        '<span style="position:absolute;inset-inline-start:-6px;top:3px;width:10px;height:10px;border-radius:50%;background:var(--accent,#16865b)"></span>' +
        '<strong>' + escapeHtml(event.event_type === 'request_created' ? 'تم إنشاء الطلب' : 'تحديث حالة الطلب') + '</strong>' +
        '<div class="muted" style="font-size:12px;margin-top:3px">' + escapeHtml(transition) + '</div>' +
        '<time class="muted" style="font-size:11px">' + escapeHtml(when) + '</time></li>';
    }).join('');
    return '<section class="notice" style="margin:10px 0;padding:12px"><strong>السجل الزمني للطلب</strong><ol style="list-style:none;padding:10px 0 0;margin:0">' + rows + '</ol><small class="muted">المراحل هنا مأخوذة من سجل تغييرات محفوظ داخل المنصة.</small></section>';
  }
  window.MaarefOrderTimeline = Object.freeze({ render: render });
})();
