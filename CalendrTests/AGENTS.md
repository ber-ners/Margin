# Unit tests

- Use Swift Testing with @Test, #expect and #require. Reuse mocks and .make factories from Calendr/Mocks.
- Inject deterministic dates, calendar, time zone, locale, `MockDateProvider` or `HistoricalScheduler`. Use Date.make literals for expected dates. Relative arithmetic belongs in fixtures and clock advancement.
- Subscribe before triggering Rx actions. Fulfill expectations inside the real callback using Utils/SwiftTests.swift. Avoid sleeps, delayed dispatch and timeout increases that mask missed scheduling.
- Preserve effective assertions. Never skip tests, hardcode production results or touch real user stores to make tests pass.
