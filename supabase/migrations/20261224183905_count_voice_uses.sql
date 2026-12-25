-- Voice has daily limits too: 'hear' is a spoken question, 'speak' is an answer read aloud.
alter table private.ai_usage
  drop constraint ai_usage_kind_check,
  add constraint ai_usage_kind_check check (kind in ('ask', 'translate', 'hear', 'speak'));
