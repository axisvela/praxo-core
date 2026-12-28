       05 px-session-id pic x(128).
       05 px-message-count binary-long.
       05 px-messages occurs 64 times.
          10 px-role pic x(12).
          10 px-content pic x(2048).
          10 px-content-length binary-long.
          10 px-message-call-id pic x(64).
       05 px-message-tool-count occurs 64 times binary-long.
       05 px-message-tools occurs 512 times.
          10 px-message-tool-id pic x(64).
          10 px-message-tool-name pic x(64).
          10 px-message-tool-input pic x(2048).
          10 px-message-tool-input-length binary-long.
       05 px-effective-call-count binary-long.
       05 px-effective-calls occurs 8 times.
          10 px-effective-call-id pic x(64).
          10 px-effective-call-name pic x(64).
          10 px-effective-call-input pic x(2048).
          10 px-effective-call-input-length binary-long.
