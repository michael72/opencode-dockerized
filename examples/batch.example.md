Example batch file for `opencode-dockerized batch` (README: "Batch Runs").
Everything before the first `@step` line is ignored, so notes like these can go here.

Run it from the project directory:
    opencode-dockerized batch batch.example.md --auto

@step agent=plan session=feature
Read the open TODO comments in src/ and write a short implementation plan
for the most important one into PLAN.md. Do not change any code yet.

@step agent=build session=feature
Implement PLAN.md. Run the tests when you are done.

@step agent=build
Review the uncommitted changes with fresh eyes (you have not seen the earlier
conversation) and list anything that looks wrong in REVIEW.md.
