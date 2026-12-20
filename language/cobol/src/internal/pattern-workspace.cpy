       01 pw-workspace.
          05 pw-status pic 9.
          05 pw-matched pic 9.
          05 pw-pat-cp occurs 4096 binary-long.
          05 pw-pat-count binary-long.
          05 pw-txt-cp occurs 8192 binary-long.
          05 pw-txt-count binary-long.
          05 pw-node-kind occurs 8192 binary-long.
          05 pw-node-a occurs 8192 binary-long.
          05 pw-node-next occurs 8192 binary-long.
          05 pw-node-min occurs 8192 binary-long.
          05 pw-node-max occurs 8192 binary-long.
          05 pw-node-count binary-long.
          05 pw-root binary-long.
          05 pw-pool-low occurs 16384 binary-long.
          05 pw-pool-high occurs 16384 binary-long.
          05 pw-pool-used binary-long.
          05 pw-lvl binary-long.
          05 pw-g-null occurs 33 pic 9.
          05 pw-g-any occurs 33 pic 9.
          05 pw-g-alt occurs 33 pic 9.
          05 pw-g-amb occurs 33 pic 9.
          05 pw-g-var occurs 33 pic 9.
          05 pw-g-inner occurs 33 pic 9.
          05 pw-g-ovct occurs 33 binary-long.
          05 pw-g-brcnt occurs 33 binary-long.
          05 pw-g-firstbr occurs 33 binary-long.
          05 pw-g-curbr occurs 33 binary-long.
          05 pw-g-tail occurs 33 binary-long.
          05 pw-gs-fna occurs 33 pic 9.
          05 pw-gs-bna occurs 33 pic 9.
          05 pw-gs-ana occurs 33 pic 9.
          05 pw-gs-vna occurs 33 pic 9.
          05 pw-gs-first.
             10 pw-gs-first-row occurs 33 times.
                15 pw-gs-first-bit pic 9 occurs 256 times.
          05 pw-gs-branch.
             10 pw-gs-branch-row occurs 33 times.
                15 pw-gs-branch-bit pic 9 occurs 256 times.
          05 pw-gs-all.
             10 pw-gs-all-row occurs 33 times.
                15 pw-gs-all-bit pic 9 occurs 256 times.
          05 pw-gs-active.
             10 pw-gs-active-row occurs 33 times.
                15 pw-gs-active-bit pic 9 occurs 256 times.
          05 pw-la-node binary-long.
          05 pw-la-cna pic 9.
          05 pw-la-fna pic 9.
          05 pw-la-null pic 9.
          05 pw-la-var pic 9.
          05 pw-la-inner pic 9.
          05 pw-la-ambig pic 9.
          05 pw-la-group pic 9.
          05 pw-la-ana pic 9.
          05 pw-la-act binary-long.
          05 pw-la-cbit pic 9 occurs 256 times.
          05 pw-la-fbit pic 9 occurs 256 times.
          05 pw-la-abit pic 9 occurs 256 times.
          05 pw-nfa-kind occurs 16384 binary-long.
          05 pw-nfa-o1 occurs 16384 binary-long.
          05 pw-nfa-o2 occurs 16384 binary-long.
          05 pw-nfa-ex occurs 16384 binary-long.
          05 pw-nfa-used binary-long.
          05 pw-nfa-start binary-long.
          05 pw-nfa-accept binary-long.
          05 pw-tstack occurs 16384 binary-long.
          05 pw-order occurs 8192 binary-long.
          05 pw-frag-start occurs 8192 binary-long.
          05 pw-frag-end occurs 8192 binary-long.
          05 pw-frag-base occurs 8192 binary-long.
          05 pw-cur-bit pic 9 occurs 16384 times.
          05 pw-nxt-bit pic 9 occurs 16384 times.
          05 pw-cur-list binary-long occurs 16384 times.
          05 pw-nxt-list binary-long occurs 16384 times.
          05 pw-queue binary-long occurs 16384 times.
          05 pw-set-n occurs 2 binary-long.
