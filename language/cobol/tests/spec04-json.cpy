       01 s04j-context.
          05 s04j-src pic x(65536).
          05 s04j-src-len binary-long.
          05 s04j-pool pic x(131072).
          05 s04j-pool-len binary-long.
          05 s04j-count binary-long.
          05 s04j-root binary-long.
          05 s04j-nodes occurs 8192 times.
             10 s04j-kind pic x.
             10 s04j-parent binary-long.
             10 s04j-key-off binary-long.
             10 s04j-key-len binary-long.
             10 s04j-val-off binary-long.
             10 s04j-val-len binary-long.
             10 s04j-start binary-long.
             10 s04j-size binary-long.
       01 s04j-opts.
          05 s04j-op pic x(16).
          05 s04j-path pic x(1024).
          05 s04j-key pic x(128).
          05 s04j-node binary-long.
          05 s04j-index binary-long.
          05 s04j-status pic x(32).
          05 s04j-found pic 9.
          05 s04j-out-node binary-long.
          05 s04j-out-count binary-long.
          05 s04j-out-len binary-long.
          05 s04j-out-text pic x(8192).
          05 s04j-intval binary-long.
          05 s04j-bval pic 9.
