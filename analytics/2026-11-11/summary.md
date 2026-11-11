# Analytics snapshot 2026-11-11
Window: 2026-10-28T00:00:00Z to 2026-11-11T00:00:00Z (UTC, 14 days)

### dau  (DailyActiveUsers, OneDay)
no data

### dau_by_platform  (DailyActiveUsers, None)
no data

### new_vs_returning  (DailyActiveUsers, None)
no data

### visits  (Visits, OneDay)
no data

### d1_retention  (ForwardD1Retention, OneDay)
no data

### d7_retention  (ForwardD7Retention, OneDay)
no data

### d30_retention  (ForwardD30Retention, OneDay)
no data

### stickiness  (DauMauStickiness, OneDay)
no data

### session_minutes  (AverageSessionLengthMinutes, OneDay)
no data

### playtime_per_dau  (AveragePlayTimeMinutesPerDAU, OneDay)
no data

### revenue  (DailyRevenue, OneDay)
no data

### paying_users  (PayingUsers, OneDay)
- days: 1, mean: 0, last 7 mean: 0, first: 0, last: 0, min: 0, max: 0

### arpu  (AverageRevenuePerUser, OneDay)
- days: 1, mean: 0, last 7 mean: 0, first: 0, last: 0, min: 0, max: 0

### economy_by_type  (EconomyTransactionCount, None)
no data

### server_crashes  (ServerCrashCount, OneDay)
no data

## Queries that failed (usually: no data yet, or metric not enabled)
- peak_ccu (PeakConcurrentPlayers): HTTP 400  {"done": true, "error": {"code": 2001, "message": "Query is not available for Universe with id 10775194591"}}
- revenue_by_product (DailyRevenue): HTTP 400  {"done": true, "error": {"code": 2001, "message": "Query Validation Errors: Query Error: Dimension ProductKey is not supported for metric DailyRevenue."}}
- funnel_step_total (FunnelStepTotalCount): HTTP 400  {"done": true, "error": {"code": 2001, "message": "Query Validation Errors: Query Error: Dimension FunnelName is filter-only for metric FunnelStepTotalCount and cannot be used as a breakdown
- funnel_step_completion (FunnelStepCompletionRate): HTTP 400  {"done": true, "error": {"code": 2001, "message": "Query Validation Errors: Query Error: Dimension FunnelName is filter-only for metric FunnelStepCompletionRate and cannot be used as a break
- funnel_step_churn (FunnelStepChurnRate): HTTP 400  {"done": true, "error": {"code": 2001, "message": "Query Validation Errors: Query Error: Dimension FunnelName is filter-only for metric FunnelStepChurnRate and cannot be used as a breakdown.
- custom_event_count (CustomEventCount): HTTP 400  {"done": true, "error": {"code": 2001, "message": "Query Validation Errors: Query Error: Dimension CustomEventName is filter-only for metric CustomEventCount and cannot be used as a breakdow
- custom_event_users (CustomEventCountUser): HTTP 400  {"done": true, "error": {"code": 2001, "message": "Query Validation Errors: Query Error: Dimension CustomEventName is filter-only for metric CustomEventCountUser and cannot be used as a brea
- client_fps (ClientFpsAvgP50): HTTP 400  {"done": true, "error": {"code": 2001, "message": "Query Error: The metric with name ClientFpsAvgP50 was not found."}}
- client_crash_rate (ClientCrashRate15m): HTTP 400  {"done": true, "error": {"code": 2001, "message": "Query is not available for Universe with id 10775194591"}}
