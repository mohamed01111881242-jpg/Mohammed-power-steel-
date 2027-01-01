/* Maaref restaurant kitchen queue — read-only operational visibility.
 * Uses the existing authorized restaurant order list; never writes order state.
 */
(function () {
  'use strict';
  const rootId = 'maarefKitchenQueue';
  const activeStates = new Set(['pending', 'confirmed', 'preparing']);
  const minute = 60 * 1000;
  function getRoot() {
    const list = document.getElementById('ordersList');
    if (!list) return null;
    let root = document.getElementById(rootId);
    if (!root) {
      root = document.createElement('section');
      root.id = rootId;
      root.className = 'panel';
      root.setAttribute('aria-live', 'polite');
      root.setAttribute('aria-label', 'طابور تجهيز المطبخ');
      root.style.marginBottom = '14px';
      list.parentNode.insertBefore(root, list);
    }
    return root;
  }
  function elapsedMinutes(createdAt, now) {
    const stamp = Date.parse(createdAt || '');
    if (!Number.isFinite(stamp)) return null;
    return Math.max(0, Math.floor((now - stamp) / minute));
  }
  function render() {
    const root = getRoot();
    if (!root) return;
    if (typeof orders === 'undefined' || !Array.isArray(orders)) {
      root.textContent = 'طابور المطبخ سيظهر بعد تحميل الطلبات.';
      return;
    }
    const now = Date.now();
    const queue = orders.filter(order => order && activeStates.has(order.order_status))
      .map(order => {
        // stage_started_at is returned as kitchen_updated_at by list_restaurant_orders_v2.
        // It is the authoritative start of the current stage, not the order creation time.
        // Only a pending order may safely fall back to request_created_at.
        const startedAt = order.kitchen_updated_at ||
          (order.order_status === 'pending' ? order.request_created_at : null);
        const age = elapsedMinutes(startedAt, now);
        const expected = Number(order.prep_minutes);
        const late = age !== null && (order.order_status === 'pending'
          ? age >= 5
          : order.order_status === 'confirmed'
            ? age >= 10
            : Number.isFinite(expected) && expected > 0 && age >= expected);
        return { order, age, late };
      }).sort((a, b) => (b.age ?? -1) - (a.age ?? -1));
    const pending = queue.filter(x => x.order.order_status === 'pending').length;
    const confirmed = queue.filter(x => x.order.order_status === 'confirmed').length;
    const preparing = queue.filter(x => x.order.order_status === 'preparing').length;
    const late = queue.filter(x => x.late).length;
    root.replaceChildren();
    const heading = document.createElement('div');
    heading.className = 'order-top';
    const title = document.createElement('strong');
    title.textContent = 'طابور تجهيز المطبخ';
    const totals = document.createElement('span');
    totals.className = 'pill';
    totals.textContent = 'طلبات جديدة: ' + pending + ' · بانتظار البدء: ' + confirmed + ' · قيد التحضير: ' + preparing + ' · متأخر: ' + late;
    heading.append(title, totals);
    root.append(heading);
    if (!queue.length) {
      const empty = document.createElement('p');
      empty.className = 'muted';
      empty.textContent = 'لا توجد طلبات تحتاج تجهيزًا الآن.';
      root.append(empty);
      return;
    }
    queue.forEach(({ order, age, late: isLate }) => {
      const row = document.createElement('div');
      row.className = 'line';
      row.style.alignItems = 'center';
      row.style.gap = '12px';
      const details = document.createElement('div');
      const name = document.createElement('strong');
      name.textContent = String(order.request_title || 'طلب مطعم');
      const meta = document.createElement('div');
      meta.className = 'muted';
      meta.textContent = (order.order_status === 'pending' ? 'بانتظار قرار المطعم' : order.order_status === 'confirmed' ? 'بانتظار بدء التجهيز' : 'قيد التحضير') +
        ' · ' + (age === null ? (order.order_status === 'preparing' ? 'وقت بدء التحضير غير متاح' : 'وقت الطلب غير متاح') : (order.order_status === 'preparing' ? 'مدة التحضير ' : order.order_status === 'pending' ? 'منذ وصول الطلب ' : 'بانتظار البدء ') + age + ' دقيقة');
      details.append(name, meta);
      const status = document.createElement('span');
      status.className = 'pill' + (isLate ? ' red' : order.order_status === 'preparing' ? ' green' : '');
      status.textContent = isLate ? 'يحتاج متابعة' : 'ضمن المتابعة';
      row.append(details, status);
      root.append(row);
    });
  }
  render();
  window.setInterval(() => { if (document.visibilityState === 'visible') render(); }, 15000);
  document.addEventListener('visibilitychange', () => {
    if (document.visibilityState === 'visible') render();
  });
})();
