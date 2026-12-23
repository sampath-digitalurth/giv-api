# Module: onboarding

Status: not built. Write the spec first: `uv run poe new-spec ONB-02 --title "Five-question survey"`.

## What it owns

| Sub-feature | Server part (expected) |
| --- | --- |
| ONB-01 Intro screen | none (app only) |
| ONB-02 Five-question survey | Survey definition; save answers |
| ONB-03 Relationship follow-up and name | Save the follow-up answers |
| ONB-04 Skip any question | Skipped answers are saved as skipped |
| ONB-05 Completion screen | The finish call |
| ONB-06 Answers saved and reused | Read answers back |
| ONB-08 Invited caregiver onboarding | The invitee's own steps for one circle |

Tables: `survey_definitions`, `survey_questions`, `survey_question_options`,
`survey_responses`, `survey_answers`, `caregiver_profiles`.

## Rules for this module

- One run per user, survey and circle (C8): on a unique clash, read the existing run and carry on.
- Finish once (A2): the finish call first runs
  `UPDATE users SET onboarding_completed_at = now() WHERE id = :me AND onboarding_completed_at IS NULL`.
  No row updated means already finished: return the existing circle, create nothing.
- Next or Skip on "You're in" saves a run for `invited_caregiver_onboarding` with that
  circle, completed or skipped, so the screen does not come back (A11).
- A skipped name stays empty; the app shows its placeholder words (C4, the team decides).
- The finish step creates the person cared for and the circle through the circles module's public.py.
- Survey answers can be health data: no answer values in logs, URLs or analytics.

## Files

`uv run poe new-endpoint onboarding <name> ...` creates router.py, schemas.py, service.py,
repository.py and models.py on first use. Already here: `errors.py`, `public.py`.
