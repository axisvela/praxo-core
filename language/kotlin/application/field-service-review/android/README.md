# Android host sketch

The tested layer is the Kotlin/JVM domain in ../FieldServiceReview.kt.
An Android host should own the inspection screen, identity, local storage,
location/camera access, and work-order dispatch.

Suggested boundary:

- Activity/Compose screen -> FieldServiceCopilot.review(...)`n- Display the review answer and draft
- Send the draft to a technician review screen
- Keep dispatch outside the agent path

This directory does not vendor the Android SDK or claim emulator/device
acceptance.
