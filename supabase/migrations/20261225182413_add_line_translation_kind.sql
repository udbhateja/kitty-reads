-- 'translate_line' is a new kind of AI use: translating a line the reader picked in the book.
-- It has its own limit. 'translate' stays for the step before every question.

alter table private.ai_usage
  drop constraint ai_usage_kind_check,
  add constraint ai_usage_kind_check check (kind in ('ask', 'translate', 'hear', 'speak', 'recap', 'translate_line'));
