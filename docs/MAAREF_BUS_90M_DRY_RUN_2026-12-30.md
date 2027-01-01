# Maaref bus 90-minute closure dry run

## What this adds
- `supabase/diagnostics/bus-90-minute-closure-dry-run.sql` is a read-only report for trips still in `open` or `full` state whose `opened_at` is at least 90 minutes old.
- It groups bookings by trip and reports confirmed, boarded, no-show, and cancelled counts.
- Trips with one or more `confirmed` bookings are reported as blocked.
- Trips without confirmed bookings are reported as eligible for review only, not automatically closed.
- A deterministic SQL assertion block checks the 89m59s, exactly-90m, and 91m time-boundary predicate.

## Safety
- The diagnostic starts a read-only transaction and rolls it back.
- It does not update trip or booking rows, invoke `bus_end_trip`, create a scheduler, or expose privileged credentials.
- It uses existing trip and booking statuses only.
- It intentionally does not infer that a boarded passenger has completed the journey. Product/operations must approve the post-boarding closure policy before an automated worker is allowed to close a trip.
- The existing `bus_end_trip` guard remains authoritative and unchanged.

## How to use
Run the SQL in a non-production database that has the reviewed Maaref bus schema. Review each returned row with the driver/operations team. The query is a snapshot: rerun it to refresh the report. It is not a notification system and does not prove scheduler availability.

## Required next tests before a mutation worker
1. Execute the diagnostic against a disposable PostgreSQL database loaded with the relevant bus migrations.
2. Seed trips at 89m59s, exactly 90m, and 91m, plus completed/cancelled trips.
3. Seed confirmed, boarded, no-show, and cancelled bookings and verify the report's classification.
4. Add a separately reviewed privileged worker with row locking, bounded batches, re-checks inside the transaction, audit events, and an authenticated scheduler.
5. Test duplicate/overlapping worker runs and prove that no confirmed passenger is silently discarded.

## Validation status
The SQL file was added to a Git branch. It has not been executed against PostgreSQL in this work session; no runtime result is claimed. No production database or scheduler was changed.


### تحديث سلامة الركاب
أضيف مانع مستقل لحالة `boarded` بجانب `confirmed`. وجود أي راكب مسجل على أنه صعد إلى المركبة يجعل قرار التقرير `BLOCKED_BOARDED_PASSENGERS`، حتى لو لم تعد هناك حجوزات confirmed. أضيفت assertions حتمية لهذين المانعين داخل تقرير SQL. هذا لا يغيّر أي رحلة؛ التقرير للقراءة فقط.


### مانع إضافي قبل أي عامل إغلاق آلي
مراجعة مصدر `public.bus_end_trip(uuid)` الحالي أظهرت أنه يرفض الإنهاء عند وجود حجز `confirmed`، لكنه لا يفحص صراحةً وجود حجز `boarded`. لذلك لا يجوز للعامل المجدول استدعاء هذه الدالة كما هي؛ فقد يغلق رحلة عليها راكب مسجل صاعد. يجب أولاً إصدار migration منفصل يضيف مانع `boarded` إلى الدالة، واختباره على قاعدة مؤقتة، ثم تصميم عامل خادمي بصلاحية محدودة وسجل تدقيق ومعالجة تكرار التنفيذ. لا يتضمن هذا PR تغيير الدالة أو إنشاء scheduler.
