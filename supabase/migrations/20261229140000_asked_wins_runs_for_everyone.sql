-- The check from 20261229060000 ran with the signed-in person's rights, which don't include asked_words: saving a scout
-- after a pass failed with "permission denied for function asked_words". It only edits the row being saved, so it can run
-- with its owner's rights.
alter function public.asked_wins() security definer;
