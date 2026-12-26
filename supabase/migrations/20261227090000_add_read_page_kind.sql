-- 'read_page' is a new kind of AI use: reading one scanned PDF page with Sarvam Document AI
-- (read-page, ticket 2.3.2). It has its own limit in `_shared/server.ts`.

alter table private.ai_usage
  drop constraint ai_usage_kind_check,
  add constraint ai_usage_kind_check check (kind in ('ask', 'translate', 'hear', 'speak', 'recap', 'translate_line', 'read_page'));
