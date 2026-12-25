(* Duck_db: bounded table engine adapter (duck-db branch).

   Phase 1 implemented the chouxiaoya-db engine bounds (ocaml-sci,
   unit 94: 4 tables / 8 columns / 32 rows / 31-byte cells) and the
   ococ [kv] semantics on top.  Phase 2 widens the adapter bounds
   toward real kv demand (JSON values at KB scale, hundreds of keys):
   16 tables, 16 columns, 4096 rows per table, 64 KiB text cells.
   Phase 6 widens again for session_message (message JSON at
   KB-MB scale, unbounded row growth): 65536 rows per table,
   1 MiB text cells.  Phase 8 widens columns 16 -> 40 for
   session_v2 (37 columns).  Rows are stored newest-first internally so
   insert stays O(1) at the row bound; [select_all] and the file
   format keep insertion order.  Persistence is still a whole-file
   rewrite per mutation: at 65536 small rows the file is ~4 MB and
   one append+save costs a full serialize+write+fsync of it (see
   docs/DUCK-DB.md phase 6 for measured numbers), so write cost
   grows linearly with total stored bytes, not with the change.
   This is an adapter-level widening, ahead of the sci engine bounds;
   out-of-bound operations still fail honestly with [Error] instead
   of truncating or fabricating rows.

   Phase 25: cold-start.  The DUCKDB3 file format stores the
   snapshot as per-table row segments behind a directory frame;
   [load] reads only magic + header + directory + journal tail,
   tables materialize segment-by-segment on first touch, and
   declared key indexes persist as index segments whose entries
   carry the row's file offset, so a key lookup fetches exactly
   the matching rows.  Row bound widens 65536 -> 262144 (the
   defgraph large档 edges table is 130000 rows in one table).
   DUCKDB1/2 files still load (full parse, as before); their
   first [save] rewrites as DUCKDB3 after keeping the original
   bytes at [<path>.bak-fmt<old>] as the rollback copy.
   Corruption inside a segment/index payload now surfaces on
   first touch of that segment (checksum-verified then), not
   at open; directory, header and journal frames are still
   fully validated at open.  See docs/DUCK-DB.md phase 25.

   Phase 27: keyed cold updates.  A still-lazy table carries
   an overlay keyed by snapshot row offset (replaced /
   tombstoned rows) plus cold-inserted rows, so
   [update_by_key] / [update_many_by_key] / [insert] on a
   cold table touch only the declared key index (built once
   per batch), the matched rows, and one journal frame --
   never the whole table.  A batch journals as a single
   checksummed 'B' frame, so a torn append drops the whole
   batch, never half of it; replay rebuilds the overlay
   without materializing.  [lookup_by] and index builds
   reconcile the overlay (read-your-writes); [select_all] /
   predicate delete / row-map still materialize, folding
   the overlay in.  See docs/DUCK-DB.md phase 27.

   Phase 28: sorted index segments + cheaper snapshot save.
   New snapshots write each declared index as a 'Y' segment:
   entries sorted by (key, insertion seq) in blocks behind a
   checksummed block directory (first/last key, offset,
   length, MD5 per block), so a cold key lookup or keyed
   update reads the directory once and binary-searches only
   the block(s) that can hold the key -- entries are decoded
   on demand, never all parsed into a hash table.  The probe
   path serves a clean snapshot (empty overlay); with an
   overlay present the full hash cache is built from the
   segment instead, reconciling read-your-writes exactly as
   before.  Phase-25 'X' index segments still load through
   that full-parse path.  Snapshot save streams frames to
   the temp file instead of assembling one whole-file string
   (and framed copies of every segment), segment spans no
   longer retain every row's bytes, and the per-row MD5
   prefix is computed once per indexed table, shared by all
   its indexes.  See docs/DUCK-DB.md phase 28.

   Phase 29: covering index segments + batch prefetch +
   lighter checksums, so a cold key lookup beats sqlite
   instead of trailing it.  New snapshots write each
   declared index as a 'Z' covering segment: like 'Y', but
   every entry also carries metadata for the non-key
   columns (Int values in full, Text byte lengths, Null),
   so [lookup_meta_by] / [lookup_many_meta_by] answer
   metadata questions (which row, how long is its text)
   from the index alone, never touching row bytes.
   [lookup_many_by] probes a whole batch first, then reads
   the matched snapshot rows in file-offset order
   (sequential prefetch) and returns results in key order.
   Block and row checksums in 'Z' segments are FNV-1a 64
   (word-at-a-time, ~10x MD5 throughput, full 8-byte value
   stored -- stronger than the old 4-byte MD5 prefix for
   accidental-corruption detection); every touched block
   and row is still fully checksum-verified before use,
   exactly as before, only cheaper.  'Y'/'X' segments keep
   their MD5 checks and still load; metadata queries on
   them fall back to fetching the row.  See
   docs/DUCK-DB.md phase 29.

   Phase 31: full-row cold lookup.  Cold probes and row
   fetches run through one reused read buffer per db
   instead of allocating a fresh string per index block
   and row (allocation page faults and GC pressure, not
   the kernel copy, dominated cold lookup): a block is
   read into the buffer, checksum-verified in full and
   searched in place, and only promoted into the block
   cache on its second touch.  Batch lookup groups keys
   by candidate index block and reads each needed block
   once, then coalesces offset-sorted row fetches whose
   gaps are small into single span reads parsed in place
   from the same buffer.  Probes/parses skip covering-
   metadata decoding for full-row queries and compare
   checksums as integers over subranges.  No format
   change: 'Z', 'Y' and 'X' segments read exactly as
   before, every touched block and row still fully
   checksum-verified before use.  See docs/DUCK-DB.md
   phase 31.

   Phase 32: single-row cold lookup.  A probed index
   block is read once, directly into a bump-allocated
   arena chunk owned by its index descriptor, verified
   in full there and cached as a view into the chunk --
   the phase-31 second-touch promotion (re-read,
   re-verify, copy) is gone, for the batch path too, so
   a batch after a batch/single run hits cached blocks
   instead of streaming them again.  The arena is capped
   per index and reset wholesale past the cap (cache and
   chunks dropped together; views never outlive the
   probe that made them).  [lookup_by] on a clean sorted
   segment takes a fused probe+fetch path (one directory
   search, allocation-light block probe, rows fetched
   through one resolved fd), falling back to the general
   path for multi-block duplicate spans, overlays and
   older segments.  New snapshots write 'W' covering
   segments: 'Z' layout, but block and row checksums
   are a four-lane FNV-1a 64 (independent lanes over
   strided words, combined injectively) that verifies
   at twice the throughput; every byte still feeds the
   64-bit check, so accidental-corruption detection is
   unchanged (a single changed word always changes its
   lane, hence the combined value).  'Z'/'Y'/'X'
   segments read exactly as before.  Every touched
   block and row is still fully verified before use,
   corruption still errors and never fabricates a row.
   See docs/DUCK-DB.md phase 32.

   Phase 33: single-lookup slow rounds.  Variance
   localization on defgraph large showed the slow rounds
   are page-cache residency / IO wait, not GC or fault
   count (both identical every round): the cold extra over
   the warm chain is first-touch index-block reads.  Two
   mechanisms shrink and smooth that touch.  (1) Adaptive
   bulk arena fill: once a probe has touched
   [bulk_trigger_blocks] distinct blocks of an index whose
   blocks fit the arena cap, the remaining blocks are read
   in one sequential read into a single arena chunk
   (kernel readahead instead of scattered random reads when
   pages were evicted) and cached as unverified views --
   verification still happens in full on first touch, a
   corrupt untouched block still answers other keys, and a
   bulk read that fails (e.g. a truncated untouched tail)
   falls back to the per-block path so only the touched
   block's own error surfaces.  Few-lookup workloads never
   trigger it and read exactly as before.  (2) New
   snapshots write 'V' covering segments when row offsets
   fit u32 and blocks fit u16 entry offsets ('W' layout
   otherwise): entry = key, u32 row offset, uvarint row
   length, 8-byte lane checksum, metadata -- the insertion
   seq is dropped (entry order inside and across blocks
   already is insertion order for equal keys) and the
   entry-offset table is u16, so a block carries ~12 fewer
   bytes per entry to read, fault in and verify.  The lane
   checksum function and every verification rule are
   unchanged; 'W'/'Z'/'Y'/'X' segments read exactly as
   before.  Entry checksums are carried as [int64] values
   instead of 8-byte substrings, one allocation less per
   matched entry.  See docs/DUCK-DB.md phase 33.

   Phase 34: load/save.  Profiling defgraph large showed
   the snapshot save split roughly into segment building,
   index building and frame checksumming, the last being
   MD5 at ~340MB/s over the whole file.  New snapshots
   are DUCKDB4: identical layout to DUCKDB3 except every
   frame trailer is the 8-byte four-lane FNV-1a 64 of the
   payload instead of the 16-byte MD5 (same corruption
   detection class the index block/row checksums already
   use; every touched frame is still verified in full
   before use, torn journal tails still drop, a complete
   frame with a bad checksum still errors).  DUCKDB3
   files load exactly as before (MD5 trailers verified);
   their first [save] rewrites as DUCKDB4 after keeping
   the original at [<path>.bak-fmt3], mirroring the
   DUCKDB1/2 upgrade rule, and older builds reject
   DUCKDB4 by magic explicitly.  Segment payloads are
   built in one pass into exact-size [Bytes] (no per-row
   buffer, no payload re-copy), index entries sort as
   parallel arrays instead of tuples, and the integer
   writers use [Buffer.add_int32_be]/[add_int64_be].
   See docs/DUCK-DB.md phase 34.

   Phase 35: incremental-compile use.  (1) A non-empty
   overlay no longer forces the full hash cache: single,
   metadata and batch lookups probe the sorted segment and
   merge the overlay (replaced / tombstoned / changed-key /
   cold-inserted rows) into the probed entries, scanning
   only the overlay itself.  (2) Journal auto-compaction:
   [save] rewrites the snapshot once accumulated journal
   frames or bytes reach configurable thresholds
   (defaults 1024 frames / 8 MiB, plus the older
   journal-outgrows-snapshot rule), instead of letting
   replay frames accumulate without bound.  (3) Change
   detection: [sync_rows] (full desired set) and
   [upsert_changed_rows] (candidate subset) compare
   lane64 row hashes -- from the covering index entry
   checksum on a cold table, no row fetch for unchanged
   rows -- write only added/modified/deleted rows, and
   return the change set.  (4) The text cell bound widens
   1 MiB -> 16 MiB so a large section fits one cell; every
   bound check reads the same constant, and the batch
   span-coalescing fetch now admits a single row larger
   than its span cap.  See docs/DUCK-DB.md phase 35.

   Phase 37: cold small-closure + file size.  New
   snapshots are DUCKDB5: table segments are 'S' payloads
   of compact serial-type cells (tag 0 Null, 1-8 Int in
   that many big-endian bytes, 9 Text with uvarint length,
   16-255 Text with the length in the tag) behind a
   uvarint row length, and declared indexes are 'U'
   covering segments (compact key cell, row offset as
   uvarint at every 16th entry and zigzag delta between,
   uvarint row length, 8-byte lane row checksum, compact
   metadata; 'V'/'W' fallback when a block would exceed
   the u16 entry-offset table).  Frame trailers stay
   lane64; DUCKDB3/4 files load exactly as before and
   their first [save] rewrites as DUCKDB5 keeping
   [<path>.bak-fmt<old>]; older builds reject DUCKDB5 by
   magic explicitly.  The adaptive bulk arena fill now
   also requires the touched blocks to be at least a
   quarter of the index: a hundred-node reverse closure
   touches ~15 blocks of a 124-block adjacency index and
   bulk-reading the other 109 cost more than the closure
   itself (measured 2.2ms -> 0.8ms cold).  Applications
   that know a walk is coming call [prefetch_index] to
   bulk-fill one index in a single sequential read
   (views stay unverified until touched, as before).
   See docs/DUCK-DB.md phase 37.

   Phase 38: index-segment slimming for small-row tables
   (the layered-DAG file was still 28% larger than
   sqlite, three covering indexes each carrying an
   8-byte row checksum per entry).  New snapshots are
   DUCKDB6: the directory records, per segment of a
   table whose average row is at most 1 KiB and which
   carries an index, a lane64 checksum per 2048-byte
   payload chunk; such a table's indexes are 'P' packed
   covering segments (u8 entry-length table instead of
   u16 offsets, Int keys delta-coded against the
   block's first key -- O(1) compares, no restart-chain
   walk -- row offsets delta-coded between 16-entry
   restarts as in 'U', absolute compact metadata, and
   no per-entry row checksum: a fetched row is verified
   against the shared segment chunk checksums, cached
   verified per db).  Larger-row tables keep 'U'
   entries with their per-row checksum, so a 3 KiB
   section fetch never reads or hashes extra chunk
   bytes.  Corruption semantics hold: a touched row's
   chunk is verified in full before the row is used, an
   untouched chunk surfaces on first touch, metadata
   answers still never touch row bytes.  Change
   detection on a packed index fetches each existing
   row to hash it (chunk cache makes the scan
   sequential); correctness is unchanged, only the
   fetch-free shortcut is given up where the checksum
   bytes were the file-size problem.  DUCKDB3/4/5 load
   as before, first [save] upgrades keeping
   [<path>.bak-fmt<old>], older builds reject DUCKDB6
   by magic.  See docs/DUCK-DB.md phase 38.

   Phase 39: packed full-row lookup cost.  Profiling
   defgraph large showed the phase-38 regression is the
   chunk miss, not the probe: a packed fetch read and
   lane64-verified a whole 2048-byte chunk into fresh
   arena pages for a ~140-byte row (hash alone is
   ~0.36us of it; the rest is the read copy, arena page
   faults and cache churn -- the 512-entry cache cleared
   wholesale twice per 1000 scattered fetches), and the
   batch path lost phase 31's span coalescing (one
   lseek+read per chunk where 'U' rows coalesced into a
   handful of span reads).  New snapshots are DUCKDB7:
   the directory chunk table is per 256-byte sub-chunk
   (8 bytes per 256 payload bytes on packed tables
   only), so a miss reads/hashes/faults an eighth of
   the bytes; the verified-chunk cache cap rises to
   8192 entries / 4 MiB of arena; batch packed fetches
   coalesce offset-sorted sub-chunk ranges into span
   reads (gap <= 8 KiB, span <= 1 MiB, as the 'U' row
   span), verifying each needed sub-chunk in full from
   the span and parsing rows in place (gap sub-chunks
   are read but not verified, exactly as gap row bytes
   are today; span chunks are not retained in the
   cache).  Packed entry-offset prefix sums and decoded
   keys now survive the bulk arena fill instead of
   being rebuilt after it, and the directory chunk
   table is kept as raw bytes instead of a boxed int64
   array (directory parse was the open cost at 8x the
   entries).  DUCKDB6 files read exactly
   as before (2048-byte chunks), DUCKDB3/4/5 as before,
   first [save] upgrades keeping [<path>.bak-fmt<old>],
   older builds reject DUCKDB7 by magic.  Corruption
   semantics unchanged: a touched row's sub-chunk(s)
   verify in full before use, untouched surfaces on
   first touch, metadata never touches row bytes.  See
   docs/DUCK-DB.md phase 39.

   Phase 40: batch span/chunk cost, no format change.
   Phase 39's batch still trailed phase 37 (~5%): its
   span path ignored the verified sub-chunk cache, so
   the two-hop shape (rows just fetched singly by one
   index, then batched by another) re-read and
   re-verified bytes already checked, span-verified
   chunks were streamed unretained, and the batch
   plumbing (probe grouping sort, slot triples with
   refs, list sorts, span take lists, probe/parse
   closures and tuples) allocated ~110 words per key
   over the single chain.  Now fully resident rows
   parse from cache views, span-verified needed
   sub-chunks are retained in the same cache, probe
   keys bucket by block, results/fetches/spans run on
   arrays, and the probe/parse helpers are top-level
   tuple-free functions.  Corruption semantics match
   the single fetch exactly.  See docs/DUCK-DB.md
   phase 40.

   Phase 42: domain layer eats the fast paths.  Until now
   no production index was ever declared ([create_index]
   was called only from tests and the defgraph bench), so
   every typed getter/list-by-key materialized its whole
   table and filtered in memory, and a cold
   [session_message_append] built the full message index.
   [Duck_backend.init_tables] now declares the domain
   indexes ([init_domain_indexes]: primary/foreign keys of
   the hot tables), and the typed getters route through
   gated keyed rows/meta hooks: they probe the persisted
   segment (overlay-merged) or an already-built cache
   when one exists, and otherwise keep the exact old scan
   -- never an O(table) hash rebuild for one get on a
   live table.  [session_message_append] answers the
   duplicate-id and max-seq questions from covering
   metadata when the segment is there; [session_v2_exists]
   likewise.  No format change (DUCKDB7); files written
   before this phase gain the declarations on first load
   and the segments at the next snapshot/compaction.
   Sync change detection is a merge-join now: candidates
   sort by key (only if not already sorted) and merge
   against the existing side streamed in key order --
   packed rows compare cell-wise against verified
   segment bytes (whole segment read+verified once on a
   streamed sync), 'U' rows against the entry checksum,
   candidate hashes stream/scratch instead of a growing
   buffer -- instead of two hash tables plus a fetched
   and parsed copy of every packed row.  Tail garbage:
   an incomplete final frame is a torn append and
   drops (next save truncates); a complete but invalid
   tail errors with its journal offset and is never
   auto-dropped, since bit rot in a committed frame is
   indistinguishable from appended garbage.
   See docs/DUCK-DB.md phase 42.

   Phase 43: save / sync cost.  Snapshot save streams
   (plan measures, then one segment or index payload is
   built, written and dropped at a time; the directory
   frame is seek-filled last; bytes identical to phase
   42, no format change), spans are parallel arrays,
   packed-guaranteed tables skip per-row checksums, and
   'P'/'U' index payloads are exact-size single-Bytes
   builds.  A verified-segment cache (32MiB cap) keeps
   sync from re-reading/re-verifying immutable snapshot
   segments; a full sync whose sorted candidates are
   byte-identical to the packed segments returns
   unchanged by whole-segment memcmp without decoding
   index entries.  [sync_hashes] / [list_key_hashes]
   add the hash-only change-detection path: candidate
   (key, [sync_row_hash]) pairs against cached existing
   key/hash arrays, no row content touched, nothing
   written.  See docs/DUCK-DB.md phase 43.

   Phase 48: cold first list.  A long single-key list
   fetched packed rows one sub-chunk lseek+read at a
   time (29.5s cold vs 0.05s warm at 10000x2KiB);
   lists with >=8 snapshot rows now take the
   batch span-coalesced fetch, same verification and
   order, no format change.  kv fsync group commit
   was measured and not taken: sequential confirmed
   writes cannot batch without delaying or weakening
   the acknowledgement.  See docs/DUCK-DB.md phase 48.

   Phase 49: explicit kv batch ([kv_set_many]).  A caller
   that already holds the whole batch up front gets one
   save/fsync for it with sequential-[kv_set] semantics and
   all-or-nothing failure; the per-call path and its
   durability acknowledgement are unchanged, no format
   change.  See docs/DUCK-DB.md phase 49.

   Phase 51: adaptive span gap for sparse scattered
   cold lists.  Span fetches start at the narrow
   bounds and widen (gap <= 1 MiB, span <= 8 MiB) for
   the rest of the fetch after two small-span reads
   prove cold (>= 1ms); warm fetches keep today's
   span plan exactly.  See docs/DUCK-DB.md phase 51.

   Phase 136: incremental compaction, first substep.
   A snapshot rewrite (journal compaction) whose base is
   the current DUCKDB7 file now reuses the segment and
   index frames of tables untouched since that snapshot
   verbatim -- checksum-verified while copying, kept at
   their old offsets so index row offsets stay valid --
   instead of materializing every table, re-encoding
   every segment and rebuilding every index when the
   journal only touched one small table.  Changed tables'
   frames append past the old snapshot end; the directory
   already points at arbitrary frame offsets, so no
   format change, and reused tables stay lazy after the
   rewrite.  Superseded frames become dead bytes inside
   the snapshot (sparse holes in the temp file); once
   dead bytes pass 1 MiB and a quarter of the reused
   bytes, or the directory would grow past the head
   space phase 138 reserves, the rewrite falls
   back to the old contiguous full rebuild, which
   reclaims them.  Atomicity is unchanged (temp file,
   fsync, rename); a corrupt reused frame fails the
   compaction with the same classified message
   materializing it raised, leaving file and journal
   untouched.  [last_compaction_stats] reports the
   reused/rebuilt/dead split of the last successful
   snapshot rewrite.  Honest bound: reused bytes are
   still read, verified and written to the temp file --
   what is saved is materialization (RSS), re-encoding
   and index rebuild, not the physical write.  See
   docs/DUCK-DB.md phase 136.

   Phase 137: incremental compaction, second substep.
   Materializing a table used to drop its snapshot
   layout, so a long-lived process that had read its
   big tables re-encoded and re-sorted them at every
   compaction, and a db built and saved in one process
   never reused anything.  Each table now records its
   base-snapshot layout ([base_layout]: segment
   offsets/lengths/row counts/chunk tables, parsed-row
   cache stripped) when it materializes unchanged and
   after every snapshot rewrite; every row-mutation
   site clears it, and the phase-136 reuse path copies
   frames of materialized-but-unchanged tables too
   (their in-memory rows stay).  No format change.
   See docs/DUCK-DB.md phase 137.

   Phase 138: incremental compaction, third substep.
   Reuse required the new directory to fit the old
   directory slot, but appending to a packed table grows
   its directory chunk table (8 bytes per 256 payload
   bytes), so ordinary append-then-compact fell back to
   a full rebuild almost every time.  A contiguous
   snapshot write now reserves directory slack -- a
   sparse hole after the directory frame, sized a
   quarter of the directory capped at 64 KiB, none for
   small directories -- and a preserving rewrite may
   grow the directory into that slack (or any dead head
   space) up to the first reused frame; growth past it
   still falls back to the full rebuild, which
   re-reserves slack.  No format change: frame offsets
   already come from the directory, so older readers
   read slack files unchanged.  See docs/DUCK-DB.md
   phase 138.

   Phase 139: incremental compaction, fourth substep.
   The preserving rewrite kept reused frames at their
   old offsets but still physically wrote every reused
   byte into the temp file.  It now first copies the
   whole snapshot range from the base file into the
   temp file with copy_file_range ([duck_stubs.c]):
   reused frames are already at their offsets, so only
   the header, directory and changed frames are then
   written from userspace, and on reflink filesystems
   (btrfs, xfs, overlayfs over either) the aligned
   range shares extents with the base -- copy-on-write
   leaves the base inode untouched -- so the reused
   bytes are not physically rewritten at all.  Reused
   frames are still read and checksum-verified before
   the rename, so a corrupt reused frame fails exactly
   as in phase 136; any copy failure (unsupported
   filesystem, cross-device, non-Linux) truncates the
   temp and falls back to the verbatim frame copy.
   [last_compaction_stats] reports the kernel-copied
   share of the reused bytes (0 on the fallback and on
   full rewrites).  Honest bound: verification still
   reads every reused byte; where the filesystem has
   no reflink the kernel copy still writes the bytes
   (dead frames included, where the frame copy left
   holes), and where it does, dead frames' extents are
   shared into the new file, so their physical space
   is reclaimed only at the next full rebuild -- the
   dead-byte threshold bounds both.  No format change.
   See docs/DUCK-DB.md phase 139.

   Phase 140: incremental compaction, fifth substep.
   Verification still read every reused byte at every
   preserving compaction.  The db value now records a
   stat fingerprint (inode, size, mtime, ctime) of the
   base file whenever it has itself written the
   snapshot or verified every reused frame in it, and
   refreshes the fingerprint across its own journal
   appends, which only extend the file past the
   snapshot.  A preserving compaction whose base file
   still matches the fingerprint -- any in-place
   rewrite moves mtime, and restoring mtime with
   utimes moves ctime -- skips the verification read
   of reused frames the kernel copy already carried.
   A cold load records no fingerprint (lazy frames
   were never verified), so the first compaction after
   load verifies exactly as phase 136/137, and any
   stat mismatch falls back to verification, so a
   corrupt reused frame still fails before the rename
   with the same classified message.  The frame-copy
   fallback still verifies (it needs the bytes).
   [last_compaction_stats] reports the verify-skipped
   share of the reused bytes.  No format change.
   See docs/DUCK-DB.md phase 140.

   Phase 141: incremental compaction, sixth substep.
   The phase-139 kernel copy carried the dead frames
   inside the snapshot range along with the reused
   ones: on reflink filesystems their extents are
   shared into the new file and the physical space
   comes back only at the next full rebuild, and
   where there is no reflink the dead bytes are
   physically written where the phase-136 frame copy
   left sparse holes.  After every frame of a
   kernel-copied preserving rewrite is written and
   verified, the dead ranges of the temp file -- the
   gaps between the new directory end and the old
   snapshot end that no reused frame covers, 4 KiB
   and up -- are hole-punched (fallocate
   PUNCH_HOLE|KEEP_SIZE, [duck_stubs.c]) before the
   fsync+rename: the directory never points into a
   dead range, shared extents are copy-on-write so
   the base inode is untouched, and any punch failure
   keeps the dead bytes exactly as phase 139.  The
   frame-copy fallback and full rewrites already
   leave holes and punch nothing.
   [last_compaction_stats] reports the dead range
   bytes punched.  No format change.  See
   docs/DUCK-DB.md phase 141.

   Phase 142: incremental compaction, seventh substep.
   A table that only grew by appends since the base
   snapshot -- new messages landing in the largest
   table, the normal OCOC shape -- still had every
   segment re-encoded and rewritten, although its base
   segments are a byte-identical prefix of the new
   table.  The recorded base layout now survives pure
   inserts (live, journal replay, and materializing an
   insert-only overlay; every other mutation site
   still clears it), and a preserving rewrite reuses
   those prefix segment frames verbatim at their old
   offsets, writes only the appended rows as new
   segment(s) past the old snapshot end, and rebuilds
   the table's indexes, whose entries cover the new
   rows too.  Kernel copy, fingerprint verify-skip
   (except prefix segments whose per-row index
   checksums must be read back) and hole punching
   apply unchanged; the packed/unpacked decision must
   match the base segments, segment payload lengths
   must match the prefix row sizes, and repeated
   append rounds regroup whole once the segment count
   drifts more than eight past the canonical grouping,
   bounding fragmentation.  [last_compaction_stats]
   reports the prefix-reused segment bytes.  No format
   change.  See docs/DUCK-DB.md phase 142.

   Phase 143: incremental compaction, eighth substep.
   An append-only table's indexes no longer rebuild
   whole: old index blocks entirely before the first
   appended key's insertion point splice verbatim into
   the new payload (prefix row offsets never move, so
   they are already byte-identical to the canonical
   rebuild's blocks), and only the remaining old
   entries are decoded and merge-sorted with the
   appended entries and re-encoded, in the same
   'P'/'U' form, so the payload is byte-identical to
   the canonical rebuild.  The old frame is located
   through the base directory (a live insert may have
   cleared [ki_snap]) and verified before use, so a
   corrupt old index fails the compaction instead of
   being masked; any doubt (mode would change, no
   whole block before the insertion point, tail entry
   over the packed bound) rebuilds canonical.
   [last_compaction_stats] reports the spliced block
   bytes.  No format change.  See docs/DUCK-DB.md
   phase 143.

   Phase 144: incremental compaction, ninth substep.
   The plan still materialized an append-only table
   whole before reusing its prefix frames and merging
   its indexes, so a cold process appending to the
   largest table paid its full row heap on every
   compaction -- the RSS the lazy load exists to
   avoid.  A still-lazy insert-only-overlay table now
   plans from the overlay rows alone when the packed
   decision is pinned by the base segment lengths and
   the segment count is within the fragmentation
   bound: prefix frames carry, appended rows group as
   before, indexes merge from their old frames, and
   the table stays lazy over the new snapshot.  An
   index that cannot merge (or any other doubt)
   materializes at write time and rebuilds canonical,
   exactly the phase 142/143 outcome.
   [last_compaction_stats] reports how many tables
   compacted without materializing.  No format
   change.  See docs/DUCK-DB.md phase 144.

   Phase 145: incremental compaction, tenth substep.
   The directory frame -- dominated by the packed
   chunk tables, 8 bytes per 256 payload bytes -- was
   still rewritten whole from userspace at every
   preserving compaction, dirtying every directory
   extent the kernel copy had just shared.  The reuse
   check already reads and verifies the old directory
   frame and the kernel copy already placed its bytes
   in the temp file at the same offset, so a
   kernel-copied preserving rewrite now writes only
   the differing runs of the new directory frame
   (gaps of up to 64 identical bytes coalesced, a
   growth tail written whole, a mostly-different
   directory written whole as before); the final file
   is byte-identical.  The frame-copy fallback and
   full rewrites write the directory whole, as
   before.  [last_compaction_stats] reports the
   unwritten share.  Honest bound: the new directory
   payload is still built and checksummed in memory;
   what is saved is the physical write and the
   copy-on-write dirtying of unchanged extents.  No
   format change.  See docs/DUCK-DB.md phase 145.

   Phase 146: incremental compaction, eleventh
   substep.  The directory payload itself -- the
   packed chunk tables again -- was still built as
   one whole string (a full-length [Buffer] plus the
   [Buffer.contents] copy) and checksummed whole on
   every snapshot rewrite.  It is now emitted as
   pieces: small header fields from one small buffer,
   each chunk table as the string the plan already
   holds, the trailer an incremental lane64 over the
   pieces.  A kernel-copied preserving rewrite diffs
   the pieces against the verified old frame and
   writes only the differing runs, exactly as phase
   145; every other path writes the pieces
   sequentially.  No directory-sized string is
   materialized and the final file is byte-identical.
   [last_compaction_stats] reports the streamed
   payload bytes.  Honest bound: the old directory
   frame is still read, verified and retained for
   the diff, and the pieces are still checksummed
   and compared byte by byte; what is saved is the
   payload materialization (two directory-sized
   allocations and the copy between them).  No
   format change.  See docs/DUCK-DB.md phase 146.

   Phase 147: incremental compaction, twelfth
   substep.  The old directory frame phase 146 left
   retained is no longer materialized at all: the
   reuse check verifies it by streaming it through a
   bounded buffer into the incremental lane64, parses
   its index entries in a second bounded-buffer pass
   that seeks over the chunk tables, and the
   phase-145 patch diff compares the new pieces
   against bounded-buffer refills from the base file.
   Two directory-sized allocations (the frame string
   and the payload copy parsed from it) and the
   directory-sized retention across the compaction
   are gone; the final file is byte-identical, a
   corrupt directory is still refused by the reuse
   check, and an unparseable one still only loses
   the index-merge entries.  [last_compaction_stats]
   reports the accepted old frame length.
   Honest bound: the old directory bytes are read
   two to three times from the page cache (verify,
   parse, diff) instead of once into memory, and the
   diff still compares byte by byte.  No format
   change.  See docs/DUCK-DB.md phase 147.

   Phase 148: incremental compaction, thirteenth
   substep.  A rebuilt segment frame was still built
   as one exact-size [Bytes] (up to the ~4 MiB
   segment cap) and its trailer, packed chunk table
   and per-row checksums computed out of that
   buffer.  All three consumers are sequential, so
   the payload is now emitted row by row through a
   bounded 16 KiB staging buffer: each flush feeds
   the incremental-lane64 trailer, the 256-byte
   chunk table (flushes start chunk-aligned) and
   the row checksums the flushed range completes or
   crosses.  No segment-sized string is
   materialized and the final file is
   byte-identical; reused and prefix segment frames
   are untouched.  [last_compaction_stats] reports
   the rebuilt segment payload bytes streamed.
   Honest bound: text bodies are copied once through
   the staging buffer (the copy the whole-string
   build also made), and index payloads are still
   built whole -- their directory precedes the
   blocks it checksums.  No format change.  See
   docs/DUCK-DB.md phase 148.

   Phase 149: incremental compaction, fourteenth
   substep.  A rebuilt index frame was still built
   whole -- one exact-size [Bytes] for 'P'/'U', per-
   block [Buffer]s copied into one payload for
   'V'/'W', and a merged append-only index spliced
   into a fresh whole payload.  Entry lengths are
   exact before any encoding, so each block is now
   encoded twice through a bounded 16 KiB staging
   buffer: once feeding only its lane64 for the
   index directory (which precedes the blocks), once
   emitting the bytes; copied merge blocks emit as
   slices of the verified old payload.  Only the
   header, its MD5 and the block directory are
   retained, and the final file is byte-identical.
   [last_compaction_stats] reports the rebuilt index
   payload bytes streamed.  Honest bound: blocks
   are encoded twice (CPU for allocation), and a
   merged index still holds the verified old index
   payload the splice reads from.  No format
   change.  See docs/DUCK-DB.md phase 149.

   Phase 150: incremental compaction, fifteenth
   substep.  The journal append every ordinary save
   takes still built its frame whole three times
   over -- one payload string per op, the 'A' batch
   payload copying them, the frame string copying
   the batch -- for a payload bounded only by the
   16 MiB journal cap.  Op payload lengths are exact
   before any encoding, so the append plan is now
   lengths only (computed before the base guard, so
   a refused append still writes nothing) and the
   payload streams through a bounded 16 KiB staging
   buffer feeding the incremental lane64, text
   bodies writing as slices of the row strings.
   [last_append_streamed_bytes] reports the payload
   bytes the most recent append streamed.  The
   appended bytes are identical and the torn-tail /
   per-op fallback semantics are unchanged.  Honest
   bound: small fields still copy once through
   staging, and the journal ops themselves (rows)
   are retained in memory until the save, as before.
   No format change.  See docs/DUCK-DB.md phase 150.

   Phase 151: incremental compaction, sixteenth
   substep.  The old frames a preserving compaction
   verifies before reusing them still came back
   whole: each reused segment/index frame (a segment
   runs to the ~4 MiB cap) was read into one string
   to checksum it, the prefix checksum fill lane64d
   each row out of a whole segment string, and an
   index merge read the old index frame whole and
   copied the payload out of it -- so a cold
   compaction with no verified-base fingerprint
   allocated every reused frame once over.
   Verification now streams each frame through a
   bounded 16 KiB buffer into the incremental
   lane64 (the frame-copy fallback re-reads the
   verified range through the same buffer, the
   prefix fill lane64s row spans as the chunks pass,
   and the merge collects the one payload it retains
   while verifying, with no raw-frame copy); the
   final file is byte-identical and a corrupt reused
   frame still fails before the rename with the same
   message.  [last_compaction_stats] reports the
   frame bytes verified streamed.  Honest bound: a
   merged index still retains its verified old
   payload, and each verification pass allocates its
   own bounded buffer.  No format change.  See
   docs/DUCK-DB.md phase 151.

   Phase 152: incremental compaction, seventeenth
   substep.  Loading a file whose journal tail holds
   batch ('A') frames still read each batch whole
   three times over -- the raw frame string, the
   payload copy cut out of it, and one [String.sub]
   copy per sub-op -- for a payload bounded only by
   the 16 MiB journal cap, on every restart that
   replays an un-compacted journal.  A batch frame is
   now checksum-verified streamed through a bounded
   16 KiB buffer first (a corrupt batch still applies
   nothing and fails with the same journal-offset
   message), then replayed one sub-op at a time read
   straight from the file.  [load_journal_streamed_bytes]
   reports the batch payload bytes the load replayed
   streamed.  Honest bound: single-op frames
   (including a keyed 'B'/'E' batch, whose entries
   list is built whole either way) and the
   MD5-trailer format keep the whole-frame read, and
   each sub-op string is still allocated as it
   applies.  No format change.  See docs/DUCK-DB.md
   phase 152.

   Phase 153: incremental compaction, eighteenth
   substep.  The first touch of a lazy table still
   read each segment frame whole twice over -- the
   raw frame string and the payload copy cut out of
   it -- before decoding the rows (themselves
   retained) out of that payload, for a segment
   bounded only by the ~4 MiB segment cap, on every
   cold start that touches the table.  A segment
   frame on a lane64 format is now checksum-verified
   streamed through a bounded 16 KiB buffer first (a
   corrupt segment still fails before any row is
   used, with the same message), then its rows are
   decoded straight from the file through the same
   bounded buffer, checks and messages mirroring the
   whole-payload parse.  [materialize_streamed_bytes]
   reports the segment payload bytes a table's
   materialization parsed streamed.  Honest bound:
   cached segments and the MD5-trailer format keep
   the whole-frame read, verification and decoding
   are two passes over the file (page cache), and
   the materialized rows are retained whole, as
   before.  No format change.  See docs/DUCK-DB.md
   phase 153.

   Phase 154: incremental compaction, nineteenth
   substep.  Building the hash cache for an index
   with no persisted segment (declared after the
   snapshot, e.g. a domain index added by an upgrade)
   still read every segment frame of the table whole
   twice over -- the raw frame string and the payload
   copy cut out of it -- to extract one key cell per
   row, for a table bounded only by the row bound.
   A segment frame on a lane64 format is now
   checksum-verified streamed through a bounded
   16 KiB buffer first (a corrupt segment still
   fails before any entry is used, with the same
   message), then scanned straight from the file
   through the same bounded buffer: non-key cells
   are skipped without allocating their text, the
   key cell is decoded, and the row bytes tee into
   one reused row-sized buffer for the MD5-prefix
   entry checksum.  [index_cache_streamed_bytes]
   reports the segment payload bytes an index's
   cache builds have scanned streamed.  Honest
   bound: the MD5-trailer format and the persisted
   index payload keep the whole-frame read,
   verification and scanning are two passes over
   the file (page cache), and the cache itself
   (keys and entries) is retained whole, as before.
   No format change.  See docs/DUCK-DB.md phase 154.

   Phase 155: incremental compaction, twentieth
   substep.  Loading still read the snapshot
   directory frame whole twice over -- the raw
   frame string and the payload copy cut out of it
   -- before parsing the table/segment/index
   directory (dominated by the packed chunk
   tables) out of that payload, on every cold
   start.  A directory frame on a lane64 format is
   now checksum-verified streamed through a bounded
   16 KiB buffer first (a corrupt directory still
   fails before any of it is used, with the same
   message), then parsed straight from the file
   through the same bounded buffer, checks and
   messages mirroring the whole-payload parse.
   [load_directory_streamed_bytes] reports the
   directory payload bytes a load parsed streamed.
   Honest bound: the chunk tables stay resident, as
   before, verification and parsing are two passes
   over the file (page cache), and the MD5-trailer
   format keeps the whole-frame read.  No format
   change.  See docs/DUCK-DB.md phase 155.

   Phase 156: incremental compaction, twenty-first
   substep.  Journal single-op frames replayed whole
   on load; they now verify and decode streamed
   through a bounded buffer, like batch frames.
   See docs/DUCK-DB.md phase 156.

   Phase 157: incremental compaction, twenty-second
   substep.  An index merge (phase 143) still
   retained the whole verified old index payload
   while splicing; it now reads the frame piecewise
   -- header+directory exact-size, one u32 per
   block, suffix blocks one at a time, copied blocks
   streamed at emit.  [cs_index_merge_old_streamed_bytes]
   reports the old payload bytes of successful
   merges.  Honest bound: the suffix entries and
   appended entries are retained, as before, and
   the frame is read in several passes (page
   cache).  No format change.  See docs/DUCK-DB.md
   phase 157.

   Phase 158: the phase-43 whole-segment unchanged
   sync fast path still serialized the candidates
   into one segment-sized [Bytes] per segment to
   memcmp against the verified segment payload, on
   every unchanged full sync; a candidate row longer
   than the stored row wrote past that buffer and
   raised instead of falling through to the merge.
   Candidates now compare in place against the
   verified payload (header, per-row length prefix
   at exact size and canonical varint width, and
   the canonical compact cell encodings), so no
   segment-sized allocation is made and any mismatch
   falls through exactly as a memcmp mismatch did.
   [sync_segment_inplace_compare_bytes] reports the
   payload bytes of segments proven equal in place.
   Honest bound: the verified payloads stay in the
   phase-43 segment cache (the gate is unchanged)
   and the candidate rows are retained by the
   caller, as before.  No format change.  See
   docs/DUCK-DB.md phase 158.

   Phase 2 also adds persistence: [save]/[load]/[open_file] use an
   own binary format (magic + length-prefixed tables/rows/cells +
   MD5 checksum), written atomically (temp file in the same
   directory, fsync, rename, mode 0600).  Corrupt or truncated files
   are rejected whole; nothing is partially loaded.  Later phases
   closed the foreign-key, FTS and full 33-table schema gaps; see
   docs/DUCK-DB.md. *)

type cell = Null | Int of int64 | Text of string

(* Phase 25 lazy snapshot source: a table loaded from a
   DUCKDB3 file keeps its rows on disk as segments until first
   touch.  Invariant: [snap = Some _] implies [rows = []] and
   [row_count] is the directory count; materializing fills
   [rows] (newest first) and clears [snap].  Any mutation
   materializes first, so the raw layer below always sees a
   plain in-memory table. *)
type snap_segment = {
  seg_offset : int; (* absolute offset of the frame *)
  seg_len : int; (* frame payload length *)
  seg_rows : int;
  (* phase 38: lane64 checksum per chunk of the segment
     payload, from the DUCKDB6/7 directory; empty when
     the table has no packed ('P') index (rows then
     carry their own checksum in the index entry).
     Phase 39: [seg_chunk_bytes] is the chunk size the
     table was written with (2048 on DUCKDB6, 256 on
     DUCKDB7), so old files verify exactly as written. *)
  (* raw big-endian table bytes, 8 per chunk; kept
     unboxed (phase 39: an int64 array boxed every entry
     at load and made directory parse the open cost) *)
  seg_chunks : string;
  seg_chunk_bytes : int;
}

type snap_table = {
  st_path : string;
  (* phase 82: inode of the file these segment offsets
     describe; a lazy open that finds a different inode
     at [st_path] is looking at a concurrent writer's
     replacement and must refuse, not read stale offsets *)
  st_ino : int option;
  st_format : int; (* 3 = MD5 frame trailers, 4/5 = lane64;
                        5 rows are compact 'S' segments *)
  st_segments : snap_segment array;
  st_cache : (cell list list * (int * int) list) option array;
}

type table = {
  name : string;
  (* mutable for phase-21 schema migration column reconcile *)
  mutable columns : string list;
  (* phase 41: cached [List.length columns] (kept in sync
     at the one reconcile site) so row parsing does not
     re-walk the column list per fetched row *)
  mutable n_columns : int;
  (* newest first; use [select_all] for insertion order *)
  mutable rows : cell list list;
  mutable row_count : int;
  mutable snap : snap_table option;
  (* Phase 27 overlay, meaningful only while [snap] is
     [Some _]: [ov_replaced] maps a snapshot row's absolute
     file offset to its replacement row ([None] = deleted);
     [ov_inserted] holds cold-inserted rows, newest first.
     [row_count] is always the logical count (overlay
     applied).  Materializing folds the overlay into [rows]
     and clears it.  [snap_stale] records that the persisted
     index segments no longer describe the logical table
     even after overlay reconciliation (the overlay was
     folded in, or a live table mutated), so index builds
     must not trust them until the next snapshot rewrite. *)
  ov_replaced : (int, cell list option) Hashtbl.t;
  mutable ov_inserted : cell list list;
  mutable snap_stale : bool;
  (* Phase 137: base-snapshot segment layout of a
     materialized table whose rows are unchanged since
     that snapshot ([st_cache] always stripped empty --
     only offsets/lengths/row counts/chunk tables are
     kept, never parsed rows).  Recorded when the table
     materializes with an empty overlay and after every
     snapshot rewrite; cleared at every row-mutation
     site, so [Some _] with [snap = None] proves the
     in-memory rows are exactly the snapshot rows and
     compaction may reuse the frames (phase 136 path).
     Meaningless while [snap] is [Some _] (the lazy
     layout lives there). *)
  mutable base_layout : snap_table option;
  (* phase 153: segment payload bytes this table's
     materialization parsed streamed (verified through
     a bounded buffer, then rows decoded straight from
     the file) instead of materializing each segment
     frame whole; cached segments and the MD5-trailer
     format are not counted *)
  mutable materialize_streamed_bytes : int;
}

let make_table name columns rows row_count snap =
  { name; columns; n_columns = List.length columns;
    rows; row_count; snap;
    ov_replaced = Hashtbl.create 16; ov_inserted = [];
    snap_stale = false; base_layout = None;
    materialize_streamed_bytes = 0 }

let overlay_nonempty t =
  Hashtbl.length t.ov_replaced > 0 || t.ov_inserted <> []

(* Phase 25 declared key index on (table, column).  [ki_snap]
   is the persisted index segment (frame offset, payload
   length) in the base file, valid only while the table is
   unmutated since that snapshot; [ki_cache] is the in-memory
   map key -> entries in insertion order.  Entries either
   point at the row bytes in the snapshot file (fetched and
   checksum-verified on lookup, no segment materialization)
   or hold a live row inserted since.  Delete/update drop
   both; insert maintains a present cache incrementally. *)
(* Row checksum carried by an index entry: phase-25/28
   segments store a 4-byte MD5 prefix, phase-29 'Z'
   segments the full 8-byte FNV-1a 64 value.  Both are
   verified over the whole row bytes before the row is
   used; the FNV form is ~10x cheaper to compute and
   stores twice the check bits. *)
type row_checksum =
  | Md5_prefix of string (* 4 bytes *)
  | Fnv64 of int64 (* phase 33: value, no substring copy *)
  | Lane64 of int64 (* phase 32 'W' / 33 'V': lane value *)
  | Chunk64
    (* phase 38 'P' packed entry: no per-entry checksum;
       the row bytes are verified against the segment's
       shared 2048-byte chunk checksums on fetch *)

(* Phase 29 covering-index metadata for one cell: Int
   values are carried in full, Text only by byte length.
   A metadata query therefore never fabricates text
   content it did not read. *)
type cell_meta =
  | Meta_null
  | Meta_int of int64
  | Meta_text_len of int

type row_meta = {
  (* snapshot file offset of the row, [None] for live /
     overlay rows that have no snapshot position *)
  meta_offset : int option;
  (* serialized row length in bytes *)
  meta_row_len : int;
  (* one entry per table column, in column order *)
  meta_cells : cell_meta list;
}

type index_entry =
  | Snap_row of int * int * row_checksum
    (* row offset, row len, row checksum *)
  | Live_row of cell list
  (* phase 27: snapshot row at this offset, replaced by the
     overlay row (identity kept so later updates and other
     index caches can find it) *)
  | Overlay_row of int * cell list

(* Phase 28 sorted ('Y') index segment descriptor: the
   block directory parsed once on first probe; block
   payloads are fetched (and MD5-verified) on demand and
   cached, so repeated probes binary-search in memory.
   The cache is cleared wholesale past a block cap, which
   bounds resident index bytes on huge indexes. *)
type sorted_block = {
  blk_first : cell;
  blk_last : cell;
  blk_offset : int; (* payload-relative *)
  blk_len : int;
  (* block checksum: 16-byte MD5 ('Y') or 8-byte FNV-1a 64
     ('Z') / lane FNV ('W'), verified in full before the
     block is searched *)
  blk_checksum : string;
  (* phase 32 interpolation estimate values of the first /
     last keys (see [key_estimate_value]), computed once
     when the directory is parsed *)
  blk_first_est : float;
  blk_last_est : float;
}

(* Phase 31: a cached index block is a view into a backing
   string (its own read, or a batch-prefetched segment span
   shared by every block).  [bv_verified] is false only for
   prefetched blocks not yet touched: verification still
   happens on first touch, before the block is searched. *)
type block_view = {
  bv_data : string;
  bv_start : int;
  bv_len : int;
  mutable bv_verified : bool;
  (* phase 38: packed entry positions (prefix sums of
     the u8 length table), computed once per view --
     recomputing per probe cost more than the probe *)
  mutable bv_offsets : int array option;
  (* phase 38: decoded packed keys, built on the second
     probe of the same view (warm walks compare in O(1)
     instead of walking the delta chain per comparison) *)
  mutable bv_keys : cell array option;
  mutable bv_probes : int;
  (* phase 40: last compact row offset decoded in this
     view (entry index, offset; index -1 = none).  A
     function of the block bytes alone, like [bv_offsets];
     batch probes visit a block's keys in ascending order
     so the restart-chain walk resumes from the previous
     entry instead of re-walking up to 15 deltas per key.
     Reset when the view is rebuilt (bulk fill), never
     trusted across different bytes. *)
  mutable bv_memo_i : int;
  mutable bv_memo_offset : int;
}

type sorted_index = {
  si_n : int;
  si_blocks : sorted_block array;
  si_block_cache : (int, block_view) Hashtbl.t;
  (* phase 32: bump arena holding cached block bytes,
     newest chunk first; [si_chunk_used] is the bump
     offset in the head chunk, [si_arena_bytes] the total
     retained chunk bytes (capped, reset wholesale with
     the cache), [si_total_block_bytes] the summed block
     lengths sizing the first chunk *)
  mutable si_chunks : Bytes.t list;
  mutable si_chunk_used : int;
  mutable si_arena_bytes : int;
  si_total_block_bytes : int;
  (* phase 29: [true] for a 'Z' covering segment, whose
     entries carry [si_meta_cols] non-key column metadata
     cells after the seq *)
  si_covering : bool;
  si_meta_cols : int;
  (* phase 32: [true] for a 'W' segment (lane checksums);
     phase 33 'V' is lane too, with slim entries *)
  si_lane : bool;
  (* phase 33: [true] for a 'V' segment (u16 entry-offset
     table, u32 row offset, uvarint row length, no seq) *)
  si_slim : bool;
  (* phase 37: [true] for a 'U' segment (compact key /
     metadata cells, delta row offsets; [si_slim] is also
     [true] for the u16 entry-offset table) *)
  si_compact : bool;
  (* phase 38: [true] for a 'P' packed segment (u8
     entry-length table, Int key / Int metadata delta
     coding between 16-entry restarts, no per-entry row
     checksum -- segment chunk checksums instead;
     [si_compact] is also [true], [si_slim] [false]) *)
  si_packed : bool;
  (* phase 33: adaptive bulk arena fill already done (or
     attempted and failed) for this descriptor; never
     retried, so a cyclic workload cannot bulk-read twice *)
  mutable si_bulk_done : bool;
}

type key_index = {
  ki_table : string;
  ki_column : string;
  mutable ki_snap : (int * int) option;
  mutable ki_cache : (cell, index_entry) Hashtbl.t option;
  (* phase 28: parsed 'Y' directory for [ki_snap], if the
     persisted segment is sorted; dropped with [ki_snap] *)
  mutable ki_sorted : sorted_index option;
  (* phase 154: segment payload bytes this index's cache
     builds have scanned streamed (cumulative on this db
     value; 0 when no scan ran or the whole-frame path
     served it) *)
  mutable ki_cache_streamed_bytes : int;
}

type journal_op =
  | JCreate of string * string list
  | JInsert of string * cell list
  | JDelete of string * cell list
  | JReplace of string * cell list * cell list
  | JCreateIndex of string * string
  (* phase 27: one keyed batch update as a single journal
     frame ('B'): table, key column, (key, new row) list.
     The old rows are not stored: replay identifies each row
     through the declared key index (exactly-one match
     required) and the frame checksum protects integrity. *)
  | JKeyedBatch of string * string * (cell * cell list) list
  (* phase 27: keyed batch delete, same single-frame rule *)
  | JKeyedDeleteBatch of string * string * cell list

(* Phase 21: schema version of the known-table shapes this db
   conforms to.  Files written before phase 21 carry no version
   and load as version 0; [load] migrates them to
   [current_schema_version] (see persistence section).  Bump the
   current version and add a migration step whenever a known
   table's columns change. *)
let current_schema_version = 1

(* Phase 23: bounded in-memory change feed for the FTS source
   tables, so the duck search index (lib/session_search.ml) can
   maintain itself incrementally instead of rescanning the
   corpus.  Every live row mutation funnels through [journal]
   below (insert / delete_where / map_rows_journal); load,
   replay and migration build a fresh [db] value, so a consumer
   keyed on the physical [db] identity plus [ch_seq] never
   misses a change.  Only the three source tables are recorded.
   The feed is capped (count and bytes); [changes_since]
   reports [Error] when the caller's watermark fell behind the
   retained window, and the consumer rebuilds from scratch.
   The feed is process-local: it is not persisted, and a
   reload from disk is a new [db] that consumers rebuild on. *)
type change = {
  ch_seq : int;
  ch_table : string;
  ch_old : cell list option;
  ch_new : cell list option;
}

(* Phase 136: split of the last successful snapshot
   rewrite (compaction): frames copied verbatim from the
   base snapshot for untouched tables vs everything else
   written (header, directory, changed tables' segment
   and index frames), plus dead bytes left inside the
   snapshot by superseded frames (0 on a contiguous
   full rewrite).  Phase 139: [cs_kernel_copied_bytes]
   is the share of the reused bytes carried by the
   kernel copy of the snapshot range instead of a
   userspace write -- all of them when that copy
   succeeded (extent-shared where the filesystem
   reflinks, kernel-copied where it does not), 0 on
   the frame-copy fallback and on full rewrites.
   Phase 140: [cs_verify_skipped_bytes] is the share
   of the reused bytes whose checksum verification
   read was skipped under a matching base-file stat
   fingerprint -- all of them when the kernel copy
   carried the frames and the fingerprint matched,
   0 otherwise.  Phase 141: [cs_hole_punched_bytes]
   is the dead range bytes hole-punched in the temp
   file of a kernel-copied preserving rewrite (gaps
   of 4 KiB and up between the new directory end and
   the old snapshot end that no reused frame covers,
   already-hole ranges included); 0 on the frame-copy
   fallback, on full rewrites, and where the
   filesystem cannot punch.  Phase 142:
   [cs_partial_reused_bytes] is the share of the reused
   bytes that are prefix segment frames of tables that
   only grew by appends since the base snapshot (their
   indexes are rebuilt, so they do not count in
   [cs_reused_tables]); 0 when no table qualified.
   Phase 143: [cs_index_merged_bytes] is the old index
   block bytes copied verbatim into the rebuilt index
   payloads of such append-only tables (the index frame
   is still rewritten whole at its new offset, so these
   bytes stay inside [cs_rebuilt_bytes], not
   [cs_reused_bytes]); 0 when no index merged.
   Phase 144: [cs_lazy_append_tables] is how many
   append-only tables compacted from their insert
   overlay alone, without materializing the snapshot
   rows (they stay lazy over the new snapshot); 0
   when none qualified or every one fell back.
   Phase 145: [cs_directory_skipped_bytes] is the
   share of the new directory frame (length prefix
   and trailer included) that the kernel copy had
   already placed byte-identically in the temp file
   and that was therefore not rewritten; these bytes
   stay inside [cs_rebuilt_bytes], not
   [cs_reused_bytes]; 0 on the frame-copy fallback,
   on full rewrites, and when the directory changed
   too much to patch.  Phase 146:
   [cs_directory_streamed_bytes] is the directory
   payload length emitted piecewise instead of
   materialized as one string -- the whole payload
   on every successful snapshot rewrite.  Phase 147:
   [cs_directory_old_streamed_bytes] is the old
   directory frame length (prefix and trailer
   included) that the reuse check verified and
   parsed, and a kernel-copied preserving rewrite
   diffed against, through a bounded buffer instead
   of materializing and retaining it; 0 when no
   reuse context was accepted (first save, foreign
   or corrupt base).  Phase 148:
   [cs_segment_streamed_bytes] is the total payload
   length of the segment frames this snapshot rewrite
   rebuilt and emitted piecewise through a bounded
   staging buffer instead of materializing each
   segment payload as one string; reused and prefix
   segment frames are not counted.  Phase 149:
   [cs_index_streamed_bytes] is the total payload
   length of the index frames this snapshot rewrite
   rebuilt (canonical or merged) and emitted
   piecewise through a bounded staging buffer
   instead of materializing each index payload as
   one string; reused index frames are not
   counted.  Phase 157:
   [cs_index_merge_old_streamed_bytes] is the old
   index payload length of every successful index
   merge, whose old frame the merge now reads
   piecewise instead of retaining whole; 0 when no
   index merged. *)
type compaction_stats = {
  cs_reused_tables : int;
  cs_reused_bytes : int;
  cs_rebuilt_bytes : int;
  cs_dead_bytes : int;
  cs_kernel_copied_bytes : int;
  cs_verify_skipped_bytes : int;
  cs_hole_punched_bytes : int;
  cs_partial_reused_bytes : int;
  cs_index_merged_bytes : int;
  (* phase 144: append-only tables compacted without
     materializing their snapshot rows *)
  cs_lazy_append_tables : int;
  (* phase 145: directory frame bytes already in place
     from the kernel copy and not rewritten *)
  cs_directory_skipped_bytes : int;
  (* phase 146: directory payload bytes emitted
     piecewise instead of materialized as one string *)
  cs_directory_streamed_bytes : int;
  (* phase 147: old directory frame bytes verified,
     parsed and diffed through a bounded buffer instead
     of materialized and retained *)
  cs_directory_old_streamed_bytes : int;
  (* phase 148: rebuilt segment payload bytes emitted
     piecewise instead of materialized whole *)
  cs_segment_streamed_bytes : int;
  (* phase 149: rebuilt index payload bytes emitted
     piecewise instead of materialized whole *)
  cs_index_streamed_bytes : int;
  (* phase 151: old frame bytes (length prefix and
     trailer included, directory excluded -- it has
     [cs_directory_old_streamed_bytes]) whose checksum
     verification streamed through a bounded buffer
     instead of materializing the frame whole: reused
     and prefix segment/index frames verified on a
     preserving rewrite, prefix checksum-fill passes
     and the old index frame of an index merge; 0 on
     a full rewrite and when a matching fingerprint
     skipped verification entirely *)
  cs_old_frame_streamed_bytes : int;
  (* phase 157: old index payload bytes of successful
     index merges, read piecewise from the verified
     frame (header+directory, suffix blocks, copied
     blocks streamed at emit) instead of retained
     whole for the merge; 0 when no index merged *)
  cs_index_merge_old_streamed_bytes : int;
}

type db = {
  mutable tables : table list;
  mutable schema_version : int;
  (* phase 7: ops since load/last save, newest first; [base_*]
     describe the on-disk DUCKDB2 file this db was loaded from /
     last saved to, so [save] can append instead of rewriting *)
  mutable journal : journal_op list;
  mutable journal_bytes : int;
  mutable journal_overflow : bool;
  (* phase 35: journal frames already appended past the
     snapshot in the base file, and the auto-compaction
     thresholds [save] checks against the accumulated
     (base + pending) journal; per-db, not persisted *)
  mutable journal_base_frames : int;
  (* phase 47: actual journal frames past the snapshot
     (one batch frame per save since phase 36), tracked
     separately from the op count above, which
     [journal_stats] has reported since phase 35; the
     auto-compaction frame threshold compares against
     real frames, so a batch save of many ops no longer
     compacts as if it were many frames *)
  mutable journal_base_real_frames : int;
  (* phase 150: journal frame payload bytes the most
     recent append streamed piecewise instead of
     materializing whole (0 before any append; an
     idle save that appends nothing leaves it) *)
  mutable last_append_streamed_bytes : int;
  (* phase 152: journal batch ('A') frame payload
     bytes this db's load replayed streamed -- verified
     through a bounded buffer, then applied one sub-op
     at a time -- instead of materializing each batch
     frame whole (0 when the load replayed no batch
     frame; single-op frames are not counted) *)
  mutable load_journal_streamed_bytes : int;
  (* phase 155: directory frame payload bytes this
     db's load verified and parsed streamed instead
     of materializing the directory frame whole
     (0 for a fresh db and for the MD5-trailer
     format's whole-frame read) *)
  mutable load_directory_streamed_bytes : int;
  (* phase 158: packed segment payload bytes the
     whole-segment unchanged sync fast path proved
     equal by comparing candidates in place against
     the verified payload, instead of serializing
     them into a segment-sized buffer to memcmp
     (0 before any such sync; a segment that
     mismatches is not counted) *)
  mutable sync_segment_inplace_compare_bytes : int;
  (* phase 47: per-table live-mutation counters, bumped
     in [journal] for every journaled op; a caller that
     captured [mutation_stamp] for the tables it read
     can tell whether any of them changed since, without
     re-listing rows.  Process-local, not persisted; a
     reload is a fresh [db] value *)
  table_mutations : (string, int) Hashtbl.t;
  mutable compact_max_frames : int;
  mutable compact_max_bytes : int;
  mutable base_path : string option;
  mutable base_len : int;
  (* phase 82: inode of the base file as loaded / last
     saved, so a journal append can tell "the file I
     loaded" from a same-size replacement another writer
     renamed over it and refuse instead of writing a
     journal frame into the replacement's snapshot
     region (index checksum corruption).  [None] for a
     fresh db that has never touched disk. *)
  mutable base_ino : int option;
  mutable snapshot_len : int;
  mutable base_torn : bool;
  (* phase 71: byte count of the torn journal tail load
     dropped (0 when [base_torn] is false) *)
  mutable base_torn_bytes : int;
  (* session_message index cache: id -> row cells, session_id ->
     max seq.  Built lazily, updated by append/insert, dropped by
     update/delete; without it append is a full scan and filling
     to the 65536-row bound is quadratic. *)
  mutable sm_index :
    ((string, cell list) Hashtbl.t * (string, int) Hashtbl.t) option;
  (* phase 23 change feed, newest first; [changes_dropped_up_to]
     is the highest [ch_seq] ever trimmed away (0 = none) *)
  mutable change_seq : int;
  mutable changes : change list;
  mutable change_count : int;
  mutable changes_bytes : int;
  mutable changes_dropped_up_to : int;
  (* phase 24: FK enforcement suspension depth; > 0 only inside
     [with_fk_suspended] (bulk import paths), never persisted *)
  mutable fk_suspend_depth : int;
  (* phase 25: declared key indexes and the on-disk format of
     the base file (0 = fresh, 1/2 = legacy, 3 = segmented);
     [save] only appends to a format-3 base *)
  mutable indexes : key_index list;
  mutable base_format : int;
  (* phase 25: cached read fd for the base file (segment /
     index / row fetches).  One per db value; a reload
     replaces the db and the old fd is left to process exit
     (reloads are rare, one fd each).  Phase 84: threads
     sharing one db value are serialized by the per-db
     lock below, so the lseek+read pair cannot interleave
     in-process either.
     Phase 83: the middle component is the pid that opened
     the fd.  Every lazy read is lseek+read on this fd, and
     a fork child inheriting it would share the parent's
     open file description -- one offset for two processes,
     so concurrent reads shift each other and report
     phantom checksum corruption on an intact file.
     [base_fd] detects a foreign pid, closes the inherited
     fd (harmless to the parent) and opens its own. *)
  mutable snap_fd : (string * int * Unix.file_descr) option;
  (* phase 38: verified segment chunks for packed-row
     fetches, keyed by (segment frame offset, chunk
     index); cleared wholesale past a cap and whenever
     the snapshot file is replaced *)
  chunk_cache : (int, string * int * int) Hashtbl.t;
  (* phase 39: packed segments of the current base file
     (chunk tables included), sorted by frame offset,
     filled at load and at snapshot save.  A packed fetch
     resolves its segment here when the table itself is
     live (the saving process probing its own snapshot,
     or a materialized table): phase 38 raised "packed
     row without snapshot" on that path, where 'U'
     entries had fetched by offset+checksum alone. *)
  mutable packed_segments : snap_segment array;
  mutable chunk_arena : Bytes.t list;
  mutable chunk_arena_used : int;
  mutable last_chunk : (int * (string * int * int)) option;
  (* phase 42: last resolved packed segment (sync scans
     resolve the same segment per row); cleared whenever
     the snapshot file is replaced *)
  mutable last_packed_seg : snap_segment option;
  (* phase 43: verified segment payloads by frame offset
     (sync bulk reads / whole-segment compare), capped at
     [seg_cache_cap] bytes and cleared wholesale past it
     and whenever the snapshot file is replaced.  Same
     trust model as the index-block arena: snapshot bytes
     are immutable in-process (journal appends land past
     [snapshot_len]); an external rewrite of the base
     file is not detected until [save]'s stat check, as
     with the arena. *)
  seg_cache : (int, string) Hashtbl.t;
  mutable seg_cache_bytes : int;
  (* phase 43: existing (key, row hash) arrays per
     (table, key column) for [sync_hashes], tagged with
     the snapshot length they describe; cleared whenever
     the snapshot file is replaced.  Only clean-segment
     builds are cached (overlay/live builds are not). *)
  sync_hash_cache :
    (string * string, int * cell array * int64 array) Hashtbl.t;
  (* phase 31: reused cold-read buffer (index blocks, row
     spans, single rows).  Contents are transient: every
     caller consumes the bytes before the next read, and
     nothing retained points into it (cached block views
     and parsed text cells own their strings). *)
  mutable read_buf : Bytes.t;
  (* phase 84: per-db recursive lock serializing threads
     that share one db value.  Every db-first entry point
     is rebound at the end of this file to run under
     [with_db_lock]; internal calls stay unlocked because
     they run inside the entry point's critical section.
     [lock_owner] is the holding thread's [Thread.id]
     ([None] when free), [lock_depth] its recursion
     depth, [lock_pid] the process that created the
     mutex (a fork child resets all three: the mutex it
     inherited may be locked by a thread that does not
     exist in the child). *)
  mutable lock_mutex : Mutex.t;
  mutable lock_owner : int option;
  mutable lock_depth : int;
  mutable lock_pid : int;
  (* phase 136: last successful snapshot rewrite split;
     [None] until this db value rewrites a snapshot *)
  mutable last_compaction : compaction_stats option;
  (* phase 140: stat fingerprint (inode, size, mtime,
     ctime) of the base file as this db value last
     wrote its snapshot or verified every reused frame
     in it, refreshed across its own journal appends.
     [None] after a cold load -- lazy frames were never
     verified -- and whenever recording failed.  A
     preserving compaction may skip the verification
     read of kernel-copied reused frames only while
     the base file still matches this fingerprint *)
  mutable verified_base : (int * int * float * float) option;
}

type error = string

(* Phase 71: discriminable open/save errors (bear's ask);
   phase 85 extends the same contract to the generic
   query paths ([select_all_classified],
   [lookup_by_classified] and twins,
   [prefetch_index_classified],
   [materialize_table_classified]); phase 86 extends it
   to the keyed write paths ([update_by_key_classified]
   and twins, [keyed_batch_classified]) and the
   change-detection paths ([sync_rows_classified],
   [upsert_changed_rows_classified],
   [sync_hashes_classified], [list_key_hashes_classified]).
   The string [error] results above stay exactly as they
   were; the [_classified] entry points (and
   Duck_backend's lock path) return
   the same message tagged with a stable [error_kind] so a
   caller can branch programmatically instead of matching
   English text.  Classification happens where the failure
   is raised, never by parsing the message afterwards:

   - [Corrupt_file]: the bytes on disk fail validation
     (bad magic, checksum mismatch, truncated snapshot /
     directory / header, a complete-but-invalid journal
     tail frame -- phase 42: that is not auto-dropped).
   - [Incomplete_tail]: a torn journal append past the
     snapshot (short frame header, or a plausible length
     whose payload/trailer never landed).  Per phase 42
     this is NOT an error: the frame was never
     fsync-acknowledged, load drops it and the next save
     truncates it.  No load/save path returns this kind
     today; a successful load reports it through
     [tail_status] instead.  The constructor exists so
     the label set is complete and stable if a future
     strict mode ever refuses a torn tail.
   - [Lock_timeout]: Duck_backend's sidecar advisory lock
     wait exceeded OPENCODE_KV_DUCK_LOCK_TIMEOUT_MS
     (phase 37).  Direct Duck_db load/save take no lock,
     so they never return this kind.
   - [Io_error]: the OS refused the operation (missing
     file on [load], missing directory / permission /
     full disk on save, short write, lock file cannot be
     opened, ...).
   - [Unsupported_file]: the file is intact but newer
     than this build (future format magic or schema
     version, unknown column from a newer schema).
   - [Other_error]: anything that is honestly none of
     the above (in-memory bound violations while
     encoding a save, schema-migration shape refusals).
     Unclassifiable failures land here, never in
     [Corrupt_file]. *)
type error_kind =
  | Corrupt_file
  | Incomplete_tail
  | Lock_timeout
  | Io_error
  | Unsupported_file
  | Other_error

type classified_error = { kind : error_kind; message : string }

let error_kind_to_string = function
  | Corrupt_file -> "corrupt"
  | Incomplete_tail -> "incomplete-tail"
  | Lock_timeout -> "lock-timeout"
  | Io_error -> "io"
  | Unsupported_file -> "unsupported"
  | Other_error -> "other"

let classified_error_to_string (e : classified_error) = e.message

let classified kind message = { kind; message }

exception Classified_error of classified_error

(* What load found past the snapshot end.  [Clean_tail]
   also covers fresh / in-memory dbs and legacy formats
   without a journal tail. *)
type tail_status =
  | Clean_tail
  | Incomplete_tail_dropped of int (* dropped byte count *)

let tail_status db =
  if db.base_torn then Incomplete_tail_dropped db.base_torn_bytes
  else Clean_tail

let incomplete_tail_dropped_bytes db =
  if db.base_torn then db.base_torn_bytes else 0

let max_tables = 40
let max_columns = 40
let max_rows = 262144
(* Phase 35: 1 MiB -> 16 MiB, so a large defgraph section
   fits one cell.  Every encode/decode/meta/key bound check
   reads this constant; over-bound cells still error
   honestly, never truncate.  A single row may exceed the
   4 MiB segment byte cap (segment grouping already allows
   that) and the 8 MiB reused read buffer (oversized rows
   allocate fresh). *)
let max_cell_bytes = 16 * 1024 * 1024

(* Phase 35 journal auto-compaction soft defaults: once
   the accumulated journal reaches either bound,
   compaction is owed but deferred out of saves carrying
   ops (phase 77; see [set_journal_compaction]). *)
let default_compact_max_frames = 1024
let default_compact_max_bytes = 8 * 1024 * 1024
let max_name_bytes = 63

let open_db () =
  { tables = []; schema_version = current_schema_version;
    journal = []; journal_bytes = 0;
    journal_overflow = false; journal_base_frames = 0;
    journal_base_real_frames = 0;
    last_append_streamed_bytes = 0;
    load_journal_streamed_bytes = 0;
    load_directory_streamed_bytes = 0;
    sync_segment_inplace_compare_bytes = 0;
    table_mutations = Hashtbl.create 16;
    compact_max_frames = default_compact_max_frames;
    compact_max_bytes = default_compact_max_bytes;
    base_path = None; base_len = 0; base_ino = None;
    snapshot_len = 0; base_torn = false; base_torn_bytes = 0;
    sm_index = None;
    change_seq = 0; changes = []; change_count = 0;
    changes_bytes = 0; changes_dropped_up_to = 0;
    fk_suspend_depth = 0; indexes = []; base_format = 0;
    snap_fd = None; chunk_cache = Hashtbl.create 64;
    packed_segments = [||];
    chunk_arena = []; chunk_arena_used = 0;
    last_chunk = None; last_packed_seg = None;
    seg_cache = Hashtbl.create 64; seg_cache_bytes = 0;
    sync_hash_cache = Hashtbl.create 16;
    read_buf = Bytes.empty;
    lock_mutex = Mutex.create (); lock_owner = None;
    lock_depth = 0; lock_pid = Unix.getpid ();
    last_compaction = None; verified_base = None }

(* Phase 84: run [f] under [db]'s recursive lock.  One db
   value may be shared by threads of one process: every
   db-first entry point in this module is rebound at the
   end of the file to go through here, so a whole
   operation (including composed domain operations like
   kv_set's select+delete+insert, and the lseek+read pair
   on the shared snap_fd -- Unix.read releases the
   runtime lock, which is where the pre-84 race lived)
   is atomic against other threads on the same db.
   Different db values lock independently.  The lock is
   recursive: callbacks ([with_fk_suspended],
   [update_by_key]'s function, [with_lock] below) may
   call back into the same db on the same thread.  A
   callback that blocks waiting for another thread that
   needs this db deadlocks, as with any mutex held
   across a callback; that is the caller's bound to
   keep.  Direct field access on the db record bypasses
   the lock, as it bypasses every other invariant.

   Fork: the child inherits the mutex possibly locked by
   a thread that does not exist there.  [lock_pid]
   mismatch resets the lock state before acquiring --
   sound because right after fork only the calling
   thread exists; a child that spawns threads before its
   first db call should call [after_fork] first (it does
   the same reset).  This does not make fork-during-an-
   operation safe: the db state itself may be
   mid-mutation, exactly as before phase 84. *)
let with_db_lock db f =
  let pid = Unix.getpid () in
  if db.lock_pid <> pid then begin
    db.lock_mutex <- Mutex.create ();
    db.lock_owner <- None;
    db.lock_depth <- 0;
    db.lock_pid <- pid
  end;
  let me = Thread.id (Thread.self ()) in
  if db.lock_owner = Some me then begin
    db.lock_depth <- db.lock_depth + 1;
    Fun.protect
      ~finally:(fun () -> db.lock_depth <- db.lock_depth - 1)
      f
  end
  else begin
    Mutex.lock db.lock_mutex;
    db.lock_owner <- Some me;
    db.lock_depth <- 1;
    Fun.protect
      ~finally:(fun () ->
        db.lock_owner <- None;
        db.lock_depth <- 0;
        Mutex.unlock db.lock_mutex)
      f
  end

(* Phase 84: compound-operation atomicity for callers:
   hold [db]'s lock across several calls (a
   read-modify-write no other thread on this db can
   interleave with).  Recursive, exception-safe.  Do
   not call Duck_backend operations on the same state
   from inside [f]: the backend takes its state mutex
   before the db lock, and the reverse order here can
   deadlock against a thread inside the backend. *)
let with_lock db f = with_db_lock db f

let stat_ino path =
  match try Some (Unix.stat path) with Unix.Unix_error _ -> None with
  | Some st -> Some st.Unix.st_ino
  | None -> None

let cells_bytes cells =
  List.fold_left
    (fun acc -> function Text s -> acc + String.length s + 8 | _ -> acc + 9)
    0 cells

(* Cap the in-memory journal: past this, [save] falls back to a
   snapshot rewrite instead of growing without bound. *)
let journal_cap_bytes = 16 * 1024 * 1024

(* Phase 23 change feed recording, called from [journal] so it
   sees exactly the live mutations (including ones past the
   persistence journal's overflow cap).  Table creation records
   nothing: a just-created source table is empty, and its rows
   arrive as inserts. *)
let change_feed_tables = [ "session_v2"; "session_message"; "session_part" ]

let record_change db table old_row new_row =
  if List.mem table change_feed_tables then begin
    db.change_seq <- db.change_seq + 1;
    let bytes =
      (match old_row with Some row -> cells_bytes row | None -> 0)
      + (match new_row with Some row -> cells_bytes row | None -> 0)
      + 32
    in
    db.changes <-
      { ch_seq = db.change_seq; ch_table = table;
        ch_old = old_row; ch_new = new_row }
      :: db.changes;
    db.change_count <- db.change_count + 1;
    db.changes_bytes <- db.changes_bytes + bytes;
    if db.change_count > 16384 || db.changes_bytes > 16 * 1024 * 1024
    then begin
      (* keep the newest half-window; anything older is dropped
         and [changes_since] will refuse watermarks behind it *)
      let rec keep count bytes acc = function
        | [] -> (List.rev acc, count, bytes, 0)
        | change :: rest ->
            let size =
              (match change.ch_old with
               | Some row -> cells_bytes row
               | None -> 0)
              + (match change.ch_new with
                 | Some row -> cells_bytes row
                 | None -> 0)
              + 32
            in
            if count >= 8192 || bytes + size > 8 * 1024 * 1024 then
              (List.rev acc, count, bytes, change.ch_seq)
            else keep (count + 1) (bytes + size) (change :: acc) rest
      in
      let kept, count, bytes, dropped = keep 0 0 [] db.changes in
      db.changes <- kept;
      db.change_count <- count;
      db.changes_bytes <- bytes;
      if dropped > db.changes_dropped_up_to then
        db.changes_dropped_up_to <- dropped
    end
  end

let change_seq db = db.change_seq

(* Changes with [ch_seq > seq], oldest first.  [Error ()] when
   [seq] is behind the retained window (or ahead of this db,
   which cannot happen for a watermark taken from it): the
   caller must rebuild rather than apply a partial feed. *)
let changes_since db seq =
  if seq = db.change_seq then Ok []
  else if seq > db.change_seq || seq < db.changes_dropped_up_to then
    Error ()
  else
    let rec take acc = function
      | change :: rest when change.ch_seq > seq ->
          take (change :: acc) rest
      | _ -> acc
    in
    Ok (take [] db.changes)

let journal_op_table = function
  | JCreate (table, _) -> table
  | JInsert (table, _) -> table
  | JDelete (table, _) -> table
  | JReplace (table, _, _) -> table
  | JCreateIndex (table, _) -> table
  | JKeyedBatch (table, _, _) -> table
  | JKeyedDeleteBatch (table, _, _) -> table

let journal db op bytes =
  let table = journal_op_table op in
  Hashtbl.replace db.table_mutations table
    (Option.value (Hashtbl.find_opt db.table_mutations table)
       ~default:0
     + 1);
  (match op with
   | JCreate _ -> ()
   | JInsert (table, row) -> record_change db table None (Some row)
   | JDelete (table, row) -> record_change db table (Some row) None
   | JReplace (table, old_row, new_row) ->
       record_change db table (Some old_row) (Some new_row)
   | JCreateIndex _ -> ()
   | JKeyedBatch _ | JKeyedDeleteBatch _ -> ());
  if not db.journal_overflow then begin
    db.journal <- op :: db.journal;
    db.journal_bytes <- db.journal_bytes + bytes;
    if db.journal_bytes > journal_cap_bytes then begin
      db.journal <- [];
      db.journal_overflow <- true
    end
  end

(* Phase 47: mutation counters for [tables], in order.
   Equal stamps on the same [db] value mean none of those
   tables journaled a live mutation in between (every
   live row mutation funnels through [journal] above;
   load/replay/migration build a fresh [db]). *)
let mutation_stamp db tables =
  List.map
    (fun table ->
      Option.value (Hashtbl.find_opt db.table_mutations table)
        ~default:0)
    tables

let column_index columns name =
  let rec go i = function
    | [] -> None
    | c :: rest -> if c = name then Some i else go (i + 1) rest
  in
  go 0 columns

let find_table db name = List.find_opt (fun t -> t.name = name) db.tables

(* Materialization lives in the persistence section (it reads
   segment frames); the raw layer calls it through this hook,
   installed at the bottom of the file.  The default is the
   identity, correct for tables that were never lazy. *)
(* Phase 71: the hook returns classified errors (a lazy
   segment can fail corrupt or io, and save/migration
   must not guess which from the message); [materialize]
   keeps the historical string result for existing
   callers. *)
let materialize_hook :
    (table -> (unit, classified_error) result) ref =
  ref (fun _ -> Ok ())

let materialize_classified t = !materialize_hook t

let materialize t =
  Result.map_error classified_error_to_string
    (materialize_classified t)

(* Keyed lookup lives in the persistence section (index
   segments); the FK layer calls it through this hook to
   answer parent/child existence from a declared index
   without materializing a cold table.  [None] = no declared
   index on that column (caller falls back to a scan);
   installed at the bottom of the file. *)
let keyed_lookup_hook :
    (db -> string -> string -> cell -> (cell list list, string) result option)
    ref =
  ref (fun _ _ _ _ -> None)

(* Phase 42: gated keyed rows/meta for the typed domain
   getters.  Unlike the FK hook above, these answer only
   when the fast path is actually fast: a persisted index
   segment that still describes the table (probe + overlay
   merge, no materialization), or an already-built hash
   cache.  [None] means "no fast path right now" and the
   caller keeps its exact pre-phase-42 scan, so a live
   table whose cache was just invalidated never pays an
   O(table) hash rebuild for one get, and a table with no
   declared index behaves exactly as before.  Installed at
   the bottom of the file. *)
let keyed_rows_hook :
    (db -> string -> string -> cell -> (cell list list, string) result option)
    ref =
  ref (fun _ _ _ _ -> None)

let keyed_meta_hook :
    (db -> string -> string -> cell -> (row_meta list, string) result option)
    ref =
  ref (fun _ _ _ _ -> None)

let keyed_rows_opt db table column key =
  !keyed_rows_hook db table column key

let keyed_meta_opt db table column key =
  !keyed_meta_hook db table column key

(* Phase 87: classified twins of the two hooks above, for
   the generic-write and identity-getter classified
   entries.  Same gating; [None] keeps the same meaning.
   Installed at the bottom of the file. *)
let keyed_lookup_classified_hook :
    (db -> string -> string -> cell ->
     (cell list list, classified_error) result option)
    ref =
  ref (fun _ _ _ _ -> None)

let keyed_rows_classified_hook :
    (db -> string -> string -> cell ->
     (cell list list, classified_error) result option)
    ref =
  ref (fun _ _ _ _ -> None)

let keyed_rows_classified_opt db table column key =
  !keyed_rows_classified_hook db table column key

(* Phase 88: classified twin of the meta hook, for
   [session_v2_exists_classified].  Same gating. *)
let keyed_meta_classified_hook :
    (db -> string -> string -> cell ->
     (row_meta list, classified_error) result option)
    ref =
  ref (fun _ _ _ _ -> None)

let keyed_meta_classified_opt db table column key =
  !keyed_meta_classified_hook db table column key

(* First parseable row for [key] through the gated keyed
   path, else [scan] (the pre-phase-42 full-table filter,
   which also defines the answer when no fast path is
   available).  Keyed rows arrive in insertion order, so
   first-parseable matches the scan's [List.find_opt] over
   parsed rows, malformed rows included.  A keyed error
   (corrupt segment/row) answers [None], exactly what the
   scan answered when [select_all] failed. *)
(* Phase 88: classified core of [keyed_first]; a keyed
   error keeps its kind instead of answering [None], and
   the scan fallback returns its own classified result.
   The historical form below swallows exactly as before. *)
let keyed_first_classified db table column key of_cells scan =
  match keyed_rows_classified_opt db table column key with
  | Some result -> Result.map (List.find_map of_cells) result
  | None -> scan ()

let keyed_first db table column key of_cells scan =
  match
    keyed_first_classified db table column key of_cells (fun () ->
        Ok (scan ()))
  with
  | Ok v -> v
  | Error _ -> None

(* All parseable rows for [key], insertion order; same
   gating and error rule as [keyed_first].  Callers keep
   their secondary filter/sort on the result. *)
let keyed_list_classified db table column key of_cells scan =
  match keyed_rows_classified_opt db table column key with
  | Some result -> Result.map (List.filter_map of_cells) result
  | None -> scan ()

let keyed_list db table column key of_cells scan =
  match
    keyed_list_classified db table column key of_cells (fun () ->
        Ok (scan ()))
  with
  | Ok rows -> rows
  | Error _ -> []

(* Phase 47: scan fallback for list-by-key on a live
   table: walk the live rows and parse only rows whose
   key cell already matches, instead of parsing every
   row of the table into a record and filtering after
   (multi-session save/list paid that per session).
   Same rows, same insertion order, same malformed-row
   skipping as the parse-all scan it replaces. *)
(* Phase 88: classified core; no table/column is
   [Other_error], a lazy materialize keeps its kind.
   The historical form swallows all of it as [[]]. *)
let scan_list_by_classified db table column value of_cells =
  match find_table db table with
  | None ->
      Error (classified Other_error ("no such table: " ^ table))
  | Some t -> (
      match (column_index t.columns column, materialize_classified t) with
      | None, _ ->
          Error
            (classified Other_error ("no such column: " ^ column))
      | Some col, Ok () ->
          let rec go acc = function
            | [] -> acc
            | cells :: rest ->
                let acc =
                  match List.nth_opt cells col with
                  | Some (Text v) when v = value -> (
                      match of_cells cells with
                      | Some row -> row :: acc
                      | None -> acc)
                  | _ -> acc
                in
                go acc rest
          in
          (* t.rows is newest-first; acc ends in
             insertion order *)
          Ok (go [] t.rows)
      | Some _, (Error _ as e) -> e)

let scan_list_by db table column value of_cells =
  match scan_list_by_classified db table column value of_cells with
  | Ok rows -> rows
  | Error _ -> []

(* Drop persisted/in-memory index state for [table] after a
   delete/update: snapshot entries would point at stale rows.
   The declaration itself stays; the index rebuilds from live
   rows on next lookup and re-persists at the next snapshot. *)
let invalidate_indexes db table =
  List.iter
    (fun ki ->
      if ki.ki_table = table then begin
        ki.ki_snap <- None;
        ki.ki_cache <- None;
        ki.ki_sorted <- None
      end)
    db.indexes

(* Insert-side index maintenance: a present cache gains the
   new row as a live entry (insertion order preserved); an
   absent cache stays absent and rebuilds on demand.  Phase
   27: on a still-lazy table the persisted segment stays
   valid -- the overlay's inserted rows reconcile it at
   index-build time, and journal replay rebuilds the same
   overlay.  On a live table with no cache to maintain, the
   persisted segment no longer describes the table. *)
let index_note_insert db t cells =
  List.iter
    (fun ki ->
      if ki.ki_table = t.name then
        match (ki.ki_cache, column_index t.columns ki.ki_column) with
        | Some cache, Some i -> (
            match List.nth_opt cells i with
            | Some key -> Hashtbl.add cache key (Live_row cells)
            | None -> ())
        | _ ->
            if t.snap = None then begin
              ki.ki_snap <- None;
              ki.ki_sorted <- None
            end)
    db.indexes

(* ---- foreign keys at the raw row layer (phase 24) ----

   The final sqlite schema has 21 REFERENCES (19 ON DELETE
   CASCADE, 2 SET NULL).  Phase 20 enforced them at the
   dispatch points (parent checks before child writes, explicit
   cascade compensation after parent deletes) and left the raw
   row functions unchecked.  This phase moves enforcement into
   the raw layer itself -- [insert] / [map_rows_journal] /
   [delete_where], the three funnels every domain row function
   goes through -- so no caller can write an orphan or leave
   one behind by forgetting a compensation step:

   - insert: a non-NULL FK cell must name an existing parent
     row, else the insert errors and writes nothing (sqlite
     foreign_keys=ON shape, including under INSERT OR IGNORE /
     OR REPLACE, which do not suppress FK violations).
   - update ([map_rows_journal]): a changed FK cell must name
     an existing parent row; changing a parent key that child
     rows still reference is rejected (ON UPDATE NO ACTION,
     the schema default).  Unchanged FK cells are not
     rechecked, so touching a legacy orphan row (imported
     before enforcement, or under suspension below) still
     works, as in sqlite.  A rejected map writes nothing.
   - delete ([delete_where]): removed parent rows cascade to
     referencing child rows (recursively: project ->
     session_v2 -> session_message -> session_part) or null
     the FK cell (SET NULL), journaling every child change so
     persistence replay and the phase-23 change feed see the
     same mutations the dispatch compensation used to make.

   Coordination with the phase-20 dispatch layer: its parent
   checks stay as early errors with the same message, and its
   cascade compensation becomes an idempotent no-op (the rows
   are already gone / nulled when it runs; every compensation
   site ignores the count or derives it from its own delete).
   Compensation that carries side effects beyond rows --
   remove_session's blob-file release, project remove's
   per-session cleanup -- still runs first and is unchanged.

   Exemption: [with_fk_suspended] is foreign_keys=OFF for a
   bounded dynamic extent -- no parent checks, no cascade, no
   SET NULL.  It exists for bulk paths whose row order cannot
   be parent-first: [import_rows] (the phase-19 stock import
   walks tables in schema order, children before parents)
   suspends internally.  Load / journal replay / compaction /
   schema reconcile build or rewrite the [db] value directly
   and never pass through the raw layer, so they need no
   switch.  v1_migration writes parent-first (global project,
   imported projects, session, then messages) and stays
   enforced.  Ordinary paths never suspend.

   Shape tolerance: an FK whose child column is absent from
   the table's current columns (pre-migration shape) or whose
   parent key column is absent is skipped -- reconcile owns
   shape drift.  A missing parent *table* is a violation: the
   parent row cannot exist.  NULL FK cells always pass, as in
   sqlite. *)

type fk_action = Fk_cascade | Fk_set_null

type fk = {
  fk_child : string;
  fk_column : string;
  fk_parent : string;
  fk_parent_column : string;
  fk_on_delete : fk_action;
}

let fk_registry =
  let cascade child column parent parent_column =
    { fk_child = child; fk_column = column; fk_parent = parent;
      fk_parent_column = parent_column; fk_on_delete = Fk_cascade }
  in
  let set_null child column parent parent_column =
    { fk_child = child; fk_column = column; fk_parent = parent;
      fk_parent_column = parent_column; fk_on_delete = Fk_set_null }
  in
  [ set_null "account_state" "active_account_id" "account" "id";
    cascade "codemode_repl_blob_ref" "session_id" "session_v2" "id";
    cascade "codemode_repl_session" "session_id" "session_v2" "id";
    cascade "env_secret" "project_id" "project" "id";
    cascade "event" "aggregate_id" "event_sequence" "aggregate_id";
    cascade "permission" "project_id" "project" "id";
    cascade "project_directory" "project_id" "project" "id";
    cascade "blob_ref_v2" "session_id" "session_v2" "id";
    cascade "blob_ref_v2" "blob_id" "blob_v2" "id";
    cascade "instruction_entry" "session_id" "session_v2" "id";
    cascade "instruction_state" "session_id" "session_v2" "id";
    cascade "blob_ref" "session_id" "session_v2" "id";
    cascade "blob_ref" "hash" "blob" "hash";
    cascade "session_asset" "session_id" "session_v2" "id";
    set_null "session_asset" "blob_id" "blob_v2" "id";
    cascade "session_inbox" "session_id" "session_v2" "id";
    cascade "session_message" "session_id" "session_v2" "id";
    cascade "session_part" "message_id" "session_message" "id";
    cascade "session_part" "session_id" "session_v2" "id";
    cascade "session_v2" "project_id" "project" "id";
    cascade "worktree" "project_id" "project" "id" ]

let fk_suspended db = db.fk_suspend_depth > 0

(* Run [f] with FK enforcement suspended (see above).  Nesting
   is allowed; the depth is restored on exception. *)
let with_fk_suspended db f =
  db.fk_suspend_depth <- db.fk_suspend_depth + 1;
  Fun.protect
    ~finally:(fun () ->
      db.fk_suspend_depth <- db.fk_suspend_depth - 1)
    f

(* Phase 87: FK refusal is a caller-shape [Other_error];
   a lazy parent/child read behind the check keeps its
   corrupt/io kind instead of flattening to a string. *)
let fk_error_classified table column parent =
  Error
    (classified Other_error
       (Printf.sprintf "FOREIGN KEY constraint failed: %s.%s -> %s"
          table column parent))

let fk_error table column parent =
  Result.map_error classified_error_to_string
    (fk_error_classified table column parent)

let fk_parent_exists_classified db fk value =
  match find_table db fk.fk_parent with
  | None -> Ok false
  | Some parent -> (
      match column_index parent.columns fk.fk_parent_column with
      | None -> Ok true
      | Some i -> (
          (* phase 27: a declared index on the parent key
             answers without materializing a cold parent *)
          match
            !keyed_lookup_classified_hook db fk.fk_parent
              fk.fk_parent_column value
          with
          | Some result -> Result.map (fun rows -> rows <> []) result
          | None ->
              Result.map
                (fun () ->
                  (* rows are newest-first, so the just-written
                     parent the common write path references is
                     found early *)
                  List.exists
                    (fun row -> List.nth_opt row i = Some value)
                    parent.rows)
                (materialize_classified parent)))

let fk_parent_exists db fk value =
  Result.map_error classified_error_to_string
    (fk_parent_exists_classified db fk value)

(* Parent-row check for one child row being inserted ([old]
   absent) or updated ([old] present: only changed FK cells
   are checked). *)
let fk_check_row_classified db table columns ?old row =
  if fk_suspended db then Ok ()
  else
    List.fold_left
      (fun acc fk ->
        Result.bind acc (fun () ->
            if fk.fk_child <> table then Ok ()
            else
              match column_index columns fk.fk_column with
              | None -> Ok ()
              | Some i ->
                  let value = List.nth_opt row i in
                  let changed =
                    match old with
                    | None -> true
                    | Some old_row -> List.nth_opt old_row i <> value
                  in
                  if not changed then Ok ()
                  else
                    match value with
                    | None | Some Null -> Ok ()
                    | Some v ->
                        Result.bind
                          (fk_parent_exists_classified db fk v)
                          (fun exists ->
                            if exists then Ok ()
                            else
                              fk_error_classified table fk.fk_column
                                fk.fk_parent)))
      (Ok ()) fk_registry

let fk_check_row db table columns ?old row =
  Result.map_error classified_error_to_string
    (fk_check_row_classified db table columns ?old row)

(* ON UPDATE NO ACTION: a parent key change is rejected while
   child rows reference the old key.  Phase 94: classified
   core (the phase-87 honesty item); the FK refusal is
   [Other_error], a lazy child read keeps its corrupt/io
   kind.  The string form below is a wrapper returning the
   historical message byte-identically. *)
let fk_check_parent_key_classified db table columns old row =
  if fk_suspended db then Ok ()
  else
    List.fold_left
      (fun acc fk ->
        Result.bind acc (fun () ->
            if fk.fk_parent <> table then Ok ()
            else
              match column_index columns fk.fk_parent_column with
              | None -> Ok ()
              | Some i -> (
                  let old_value = List.nth_opt old i in
                  if old_value = List.nth_opt row i then Ok ()
                  else
                    match old_value with
                    | None | Some Null -> Ok ()
                    | Some v -> (
                        match find_table db fk.fk_child with
                        | None -> Ok ()
                        | Some child -> (
                            match
                              column_index child.columns fk.fk_column
                            with
                            | None -> Ok ()
                            | Some ci -> (
                                match
                                  !keyed_lookup_classified_hook db
                                    fk.fk_child fk.fk_column v
                                with
                                | Some result ->
                                    Result.bind result (fun rows ->
                                        if rows <> [] then
                                          fk_error_classified
                                            fk.fk_child fk.fk_column
                                            fk.fk_parent
                                        else Ok ())
                                | None ->
                                    Result.bind
                                      (materialize_classified child)
                                      (fun () ->
                                        if
                                          List.exists
                                            (fun r ->
                                              List.nth_opt r ci = Some v)
                                            child.rows
                                        then
                                          fk_error_classified
                                            fk.fk_child fk.fk_column
                                            fk.fk_parent
                                        else Ok ())))))))
      (Ok ()) fk_registry

let fk_check_parent_key db table columns old row =
  Result.map_error classified_error_to_string
    (fk_check_parent_key_classified db table columns old row)

(* Commit precomputed (old, new) row pairs for [t], journaling
   each changed row as a replace so replay preserves row
   position. *)
let raw_map_rows db t pairs =
  if List.exists (fun (old, row') -> old <> row') pairs then begin
    invalidate_indexes db t.name;
    t.snap_stale <- true;
    t.base_layout <- None
  end;
  t.rows <- List.map snd pairs;
  List.iter
    (fun (old, row') ->
      if row' <> old then
        journal db (JReplace (t.name, old, row'))
          (cells_bytes old + cells_bytes row' + 32))
    pairs;
  if
    t.name = "session_message"
    && List.exists (fun (old, row') -> old <> row') pairs
  then db.sm_index <- None

(* Map rows of [t] through [f] as one update: FK checks run on
   every changed row before anything is written, so a rejected
   update leaves the table untouched.  Phase 94: classified
   core on the classified FK/materialize cores; the string
   form is a wrapper returning the historical message
   byte-identically. *)
let map_rows_journal_classified db t f =
  match materialize_classified t with
  | Error _ as e -> e
  | Ok () ->
  let pairs = List.map (fun row -> (row, f row)) t.rows in
  let rec validate = function
    | [] -> Ok ()
    | (old, row') :: rest when old = row' -> validate rest
    | (old, row') :: rest ->
        Result.bind
          (fk_check_row_classified db t.name t.columns ~old row')
          (fun () ->
            Result.bind
              (fk_check_parent_key_classified db t.name t.columns old
                 row')
              (fun () -> validate rest))
  in
  match validate pairs with
  | Error _ as e -> e
  | Ok () ->
      raw_map_rows db t pairs;
      Ok ()

let map_rows_journal db t f =
  Result.map_error classified_error_to_string
    (map_rows_journal_classified db t f)

(* ON DELETE CASCADE / SET NULL for [removed] parent rows,
   recursively.  Idempotent: rows a dispatch compensation
   already removed or nulled are simply not found again. *)
let rec fk_cascade_classified db parent_name parent_columns removed =
  if removed = [] || fk_suspended db then Ok ()
  else
    List.fold_left
      (fun acc fk ->
        Result.bind acc (fun () -> fk_cascade_one_classified db parent_name parent_columns removed fk))
      (Ok ()) fk_registry

and fk_cascade_one_classified db parent_name parent_columns removed fk =
  if fk.fk_parent = parent_name then
    match
      ( column_index parent_columns fk.fk_parent_column,
        find_table db fk.fk_child )
    with
    | Some pi, Some child -> (
        match column_index child.columns fk.fk_column with
        | None -> Ok ()
        | Some ci ->
            Result.bind (materialize_classified child) (fun () ->
            let keys =
              List.filter_map
                (fun row ->
                  match List.nth_opt row pi with
                  | None | Some Null -> None
                  | Some v -> Some v)
                removed
            in
            if keys = [] then Ok ()
            else
              match fk.fk_on_delete with
              | Fk_cascade ->
                  let gone, kept =
                    List.partition
                      (fun row ->
                        match List.nth_opt row ci with
                        | Some v -> List.mem v keys
                        | None -> false)
                      child.rows
                  in
                  if gone = [] then Ok ()
                  else begin
                    child.rows <- kept;
                    child.row_count <- List.length kept;
                    if child.name = "session_message" then
                      db.sm_index <- None;
                    invalidate_indexes db child.name;
                    child.snap_stale <- true;
                    child.base_layout <- None;
                    List.iter
                      (fun row ->
                        journal db (JDelete (child.name, row))
                          (cells_bytes row + 32))
                      gone;
                    fk_cascade_classified db child.name child.columns gone
                  end
              | Fk_set_null ->
                  let pairs =
                    List.map
                      (fun row ->
                        ( row,
                          match List.nth_opt row ci with
                          | Some v when List.mem v keys ->
                              List.mapi
                                (fun i c ->
                                  if i = ci then Null else c)
                                row
                          | _ -> row ))
                      child.rows
                  in
                  raw_map_rows db child pairs;
                  Ok ()))
    | _ -> Ok ()
  else Ok ()

let fk_cascade db parent_name parent_columns removed =
  Result.map_error classified_error_to_string
    (fk_cascade_classified db parent_name parent_columns removed)

let fk_cascade_one db parent_name parent_columns removed fk =
  Result.map_error classified_error_to_string
    (fk_cascade_one_classified db parent_name parent_columns removed
       fk)

(* Phase 87: generic non-keyed write classified entries.
   Shape/bound/FK refusals are [Other_error]; a lazy
   parent/child read behind insert/delete keeps its
   corrupt/io kind.  String forms are wrappers returning
   the historical message byte-identically. *)
let create_table_classified db name columns =
  if String.length name > max_name_bytes then
    Error
      (classified Other_error
         ("table name over " ^ string_of_int max_name_bytes ^ " bytes"))
  else if List.length columns > max_columns then
    Error
      (classified Other_error
         ("over " ^ string_of_int max_columns ^ " columns"))
  else if find_table db name <> None then
    Error (classified Other_error ("table exists: " ^ name))
  else if List.length db.tables >= max_tables then
    Error
      (classified Other_error
         ("over " ^ string_of_int max_tables ^ " tables"))
  else begin
    db.tables <- db.tables @ [ make_table name columns [] 0 None ];
    journal db (JCreate (name, columns)) 64;
    Ok ()
  end

let create_table db name columns =
  Result.map_error classified_error_to_string
    (create_table_classified db name columns)

let check_cells_classified cells =
  let rec go = function
    | [] -> Ok ()
    | Text s :: _ when String.length s > max_cell_bytes ->
        Error
          (classified Other_error
             ("cell over " ^ string_of_int max_cell_bytes ^ " bytes"))
    | _ :: rest -> go rest
  in
  go cells

let check_cells cells =
  Result.map_error classified_error_to_string
    (check_cells_classified cells)

(* Insert one row.  Phase 27: on a still-lazy table the row
   goes to the overlay's inserted list -- no materialization
   (an FK parent check may still materialize the *parent*
   table when it has no declared index on its key). *)
let insert_classified db name cells =
  match find_table db name with
  | None -> Error (classified Other_error ("no such table: " ^ name))
  | Some t ->
      if List.length cells <> List.length t.columns then
        Error (classified Other_error "column count mismatch")
      else if t.row_count >= max_rows then
        Error
          (classified Other_error
             ("over " ^ string_of_int max_rows ^ " rows"))
      else
        match
          Result.bind (check_cells_classified cells) (fun () ->
              fk_check_row_classified db name t.columns cells)
        with
        | Error _ as e -> e
        | Ok () ->
            (match t.snap with
             | Some _ -> t.ov_inserted <- cells :: t.ov_inserted
             | None ->
                 t.rows <- cells :: t.rows;
                 t.snap_stale <- true
                 (* phase 142: a pure append keeps the
                    base layout -- the snapshot rows are
                    still a byte-identical prefix, so
                    compaction can reuse their segment
                    frames; the stale flag already records
                    that the persisted index no longer
                    describes the table *));
            t.row_count <- t.row_count + 1;
            index_note_insert db t cells;
            (* phase 47: keep a built session_message index
               current on insert (upsert-added rows arrive
               here); before, a pure-added batch left it
               stale and [session_message_get] missed the
               new row until an unrelated invalidation *)
            (if name = "session_message" then
               match (db.sm_index, cells) with
               | Some (by_id, max_seq),
                 [ Text id; Text session_id; Text _; Int seq;
                   Int _; Int _; Text _ ] ->
                   Hashtbl.replace by_id id cells;
                   let seq = Int64.to_int seq in
                   if
                     seq
                     > Option.value
                         (Hashtbl.find_opt max_seq session_id)
                         ~default:(-1)
                   then Hashtbl.replace max_seq session_id seq
               | _ -> ());
            journal db (JInsert (name, cells)) (cells_bytes cells + 32);
            Ok ()

let insert db name cells =
  Result.map_error classified_error_to_string
    (insert_classified db name cells)

(* Phase 85: query-path classified errors.  [Other_error]
   covers caller-shape refusals (no such table/column,
   no declared index, base file replaced under us);
   corrupt/io keep their phase-71 meanings and messages.
   The string forms below are wrappers returning the
   historical message byte-identically. *)
let select_all_classified db name =
  match find_table db name with
  | None -> Error (classified Other_error ("no such table: " ^ name))
  | Some t ->
      Result.map (fun () -> List.rev t.rows) (materialize_classified t)

let select_all db name =
  Result.map_error classified_error_to_string
    (select_all_classified db name)

let materialize_table_classified db name =
  match find_table db name with
  | None -> Error (classified Other_error ("no such table: " ^ name))
  | Some t -> materialize_classified t

(* Phase 25 introspection: is [name]'s row data in memory
   (false = still lazy segments on disk)?  Unknown table
   counts as materialized (nothing to load). *)
let table_materialized db name =
  match find_table db name with
  | None -> true
  | Some t -> t.snap = None

(* Phase 153: segment payload bytes [name]'s
   materialization parsed streamed; 0 before it
   materializes and for an unknown table. *)
let materialize_streamed_bytes db name =
  match find_table db name with
  | None -> 0
  | Some t -> t.materialize_streamed_bytes

(* Delete matching rows; FK ON DELETE actions run on the
   removed rows (see [fk_cascade]).  The count is rows removed
   from [name] itself, not cascaded child rows. *)
let delete_where_classified db name pred =
  match find_table db name with
  | None -> Error (classified Other_error ("no such table: " ^ name))
  | Some t -> (
      match materialize_classified t with
      | Error _ as e -> e
      | Ok () ->
          let removed, kept = List.partition pred t.rows in
          t.rows <- kept;
          t.row_count <- List.length kept;
          if name = "session_message" && removed <> [] then
            db.sm_index <- None;
          if removed <> [] then begin
            invalidate_indexes db name;
            t.snap_stale <- true;
            t.base_layout <- None
          end;
          List.iter
            (fun row ->
              journal db (JDelete (name, row)) (cells_bytes row + 32))
            removed;
          Result.map
            (fun () -> List.length removed)
            (fk_cascade_classified db name t.columns removed))

let delete_where db name pred =
  Result.map_error classified_error_to_string
    (delete_where_classified db name pred)

(* ---- kv semantics on top (lib/kv.ml shape) ---- *)

let kv_table = "kv"
let kv_columns = [ "key"; "value"; "time_created"; "time_updated" ]

let kv_init db =
  match create_table db kv_table kv_columns with
  | Ok () -> Ok ()
  | Error _ when find_table db kv_table <> None -> Ok ()
  | Error _ as e -> e

(* Phase 87: identity getters classified.  The historical
   forms swallow every failure as missing/empty, so a
   corrupt or unreadable kv/machine/account_state table
   is indistinguishable from no data; the classified
   twins surface the kind (corrupt/io/other, incl. no
   such table) and the historical forms keep swallowing
   exactly as before. *)
let kv_get_classified db key =
  let find rows =
    List.find_map
      (function
        | [ Text k; Text v; _; _ ] when k = key -> Some v | _ -> None)
      rows
  in
  match keyed_rows_classified_opt db kv_table "key" (Text key) with
  | Some result -> Result.map find result
  | None -> Result.map find (select_all_classified db kv_table)

let kv_get db key =
  match kv_get_classified db key with Ok v -> v | Error _ -> None

let kv_set db ~now_ms key value =
  (* validate first: a rejected replace must not lose the old row.
     Phase 73: an update preserves time_created and bumps only
     time_updated, matching the sqlite ON CONFLICT DO UPDATE
     SET value/time_updated shape (identity row equivalence);
     the previous delete+insert reset time_created to now. *)
  match check_cells [ Text key; Text value ] with
  | Error _ as e -> e
  | Ok () -> (
      let existing_created =
        match select_all db kv_table with
        | Ok rows ->
            List.find_map
              (function
                | [ Text k; _; Int created; _ ] when k = key ->
                    Some created
                | _ -> None)
              rows
        | Error _ -> None
      in
      match kv_get db key with
      | Some _ ->
          let created = Option.value existing_created ~default:now_ms in
          let _ =
            delete_where db kv_table (function
              | Text k :: _ -> k = key | _ -> false)
          in
          insert db kv_table
            [ Text key; Text value; Int created; Int now_ms ]
      | None ->
          insert db kv_table
            [ Text key; Text value; Int now_ms; Int now_ms ])

(* Phase 95: classified twins for the identity writes
   (kv / machine / account_state, the phase-87 getter
   trio).  The plain [kv_set] above swallows both of its
   internal reads: on a corrupt or deleted-base kv table
   it reads "no such key" and inserts a duplicate row
   for an existing key (200 -> 201 rows, time_created
   reset), reporting [Ok].  The classified twin refuses
   on the classified internal reads (kind at the raise
   site, historical message verbatim) and writes
   nothing; it also propagates a failed delete instead
   of inserting over it.  The plain form keeps its exact
   historical behaviour, swallowing included -- the twin
   is the safe shape. *)
let kv_set_classified db ~now_ms key value =
  match check_cells_classified [ Text key; Text value ] with
  | Error _ as e -> e
  | Ok () -> (
      match select_all_classified db kv_table with
      | Error _ as e -> e
      | Ok rows -> (
          let existing_created =
            List.find_map
              (function
                | [ Text k; _; Int created; _ ] when k = key ->
                    Some created
                | _ -> None)
              rows
          in
          match kv_get_classified db key with
          | Error _ as e -> e
          | Ok (Some _) ->
              let created =
                Option.value existing_created ~default:now_ms
              in
              Result.bind
                (delete_where_classified db kv_table (function
                  | Text k :: _ -> k = key | _ -> false))
                (fun _ ->
                  insert_classified db kv_table
                    [ Text key; Text value; Int created; Int now_ms ])
          | Ok None ->
              insert_classified db kv_table
                [ Text key; Text value; Int now_ms; Int now_ms ]))

(* Phase 49: explicit batch set.  The caller hands over the
   whole batch up front, so one [save] (one journal append,
   one fsync) persists it -- unlike sequential [kv_set]+save
   calls, whose per-call durability acknowledgement cannot be
   group-committed without weakening it (phase 48).  Semantics
   are exactly sequential [kv_set] applied in list order (same
   rows, same row order, duplicate keys last-wins, same
   timestamps), except failure is all-or-nothing: every pair
   is cell-validated and the net-new-key capacity is checked
   before any row changes, so a rejected batch applies none
   of it (sequential calls would have applied the prefix).
   An empty batch is [Ok ()] and touches nothing.  The kv
   table is materialized by the pre-check (kv is small by
   design); a missing/corrupt kv table errors before any
   change, where sequential [kv_set] would error per call. *)
let kv_set_many_classified db ~now_ms pairs =
  match pairs with
  | [] -> Ok ()
  | _ -> (
      let rec validate = function
        | [] -> Ok ()
        | (key, value) :: rest -> (
            match check_cells_classified [ Text key; Text value ] with
            | Ok () -> validate rest
            | Error _ as e -> e)
      in
      match validate pairs with
      | Error _ as e -> e
      | Ok () -> (
          match select_all_classified db kv_table with
          | Error _ as e -> e
          | Ok rows ->
              let existing =
                List.filter_map
                  (function Text k :: _ -> Some k | _ -> None)
                  rows
              in
              let new_keys =
                List.fold_left
                  (fun acc (key, _) ->
                    if List.mem key existing || List.mem key acc
                    then acc
                    else key :: acc)
                  [] pairs
              in
              if List.length rows + List.length new_keys > max_rows
              then
                Error
                  (classified Other_error
                     ("over " ^ string_of_int max_rows ^ " rows"))
              else
                (* pre-validated: each [kv_set_classified] now
                   succeeds; propagate defensively if that ever
                   changes *)
                let rec apply = function
                  | [] -> Ok ()
                  | (key, value) :: rest -> (
                      match kv_set_classified db ~now_ms key value with
                      | Ok () -> apply rest
                      | Error _ as e -> e)
                in
                apply pairs))

let kv_set_many db ~now_ms pairs =
  Result.map_error classified_error_to_string
    (kv_set_many_classified db ~now_ms pairs)

let kv_delete_classified db key =
  delete_where_classified db kv_table (function
    | Text k :: _ -> k = key | _ -> false)

let kv_delete db key =
  Result.map_error classified_error_to_string
    (kv_delete_classified db key)

(* Phase 50: explicit batch delete, mirror of [kv_set_many]
   (phase 49).  One [save] (one journal append, one fsync)
   persists the whole batch.  Semantics are sequential
   [kv_delete] in list order -- missing keys are no-ops,
   duplicates delete once -- except a missing/corrupt kv
   table errors before any change (all-or-nothing on the
   only failure mode; deletes have no cell/capacity bound).
   An empty batch is [Ok 0] and touches nothing, even
   without a kv table.  Returns rows actually removed. *)
let kv_delete_many_classified db keys =
  match keys with
  | [] -> Ok 0
  | _ -> (
      match select_all_classified db kv_table with
      | Error _ as e -> e
      | Ok _ ->
          let rec apply acc = function
            | [] -> Ok acc
            | key :: rest -> (
                match kv_delete_classified db key with
                | Ok n -> apply (acc + n) rest
                | Error _ as e -> e)
          in
          apply 0 keys)

let kv_delete_many db keys =
  Result.map_error classified_error_to_string
    (kv_delete_many_classified db keys)

let kv_scan_prefix_classified db prefix =
  Result.map
    (fun rows ->
      rows
      |> List.filter_map (function
           | [ Text k; Text v; _; _ ]
             when String.length k >= String.length prefix
                  && String.sub k 0 (String.length prefix) = prefix ->
               Some (k, v)
           | _ -> None)
      |> List.sort (fun (a, _) (b, _) -> String.compare a b))
    (select_all_classified db kv_table)

let kv_scan_prefix db prefix =
  match kv_scan_prefix_classified db prefix with
  | Ok rows -> rows
  | Error _ -> []

(* All kv rows with timestamps (phase 19, mcp prune). *)
let kv_rows_classified db =
  Result.map
    (fun rows ->
      List.filter_map
        (function
          | [ Text k; Text v; Int created; Int updated ] ->
              Some (k, v, created, updated)
          | _ -> None)
        rows)
    (select_all_classified db kv_table)

let kv_rows db =
  match kv_rows_classified db with Ok rows -> rows | Error _ -> []

(* ---- machine / account_state semantics (phase 4) ----

   Shapes mirror sqlite_store schema: machine(id text PK, key text
   NULL until joined, time_created integer); account_state(id
   integer PK, active_account_id text, active_org_id text) as a
   singleton row id=1.  The account_state FK to account(id) ON
   DELETE SET NULL is enforced at the raw row layer since
   phase 24 (see [fk_registry]). *)

let machine_table = "machine"
let machine_columns = [ "id"; "key"; "time_created" ]

let machine_init db =
  match create_table db machine_table machine_columns with
  | Ok () -> Ok ()
  | Error _ when find_table db machine_table <> None -> Ok ()
  | Error _ as e -> e

(* INSERT ... ON CONFLICT(id) DO NOTHING *)
let machine_insert_ignore_classified db ~now_ms id =
  match check_cells_classified [ Text id ] with
  | Error _ as e -> e
  | Ok () -> (
      match select_all_classified db machine_table with
      | Error _ as e -> e
      | Ok rows ->
          if
            List.exists
              (function Text k :: _ -> k = id | _ -> false)
              rows
          then Ok ()
          else
            insert_classified db machine_table
              [ Text id; Null; Int now_ms ])

let machine_insert_ignore db ~now_ms id =
  Result.map_error classified_error_to_string
    (machine_insert_ignore_classified db ~now_ms id)

(* UPDATE machine SET key = ? WHERE id = ? (no row: no-op, as SQL) *)
let machine_set_key_classified db id key =
  match check_cells_classified [ Text id; Text key ] with
  | Error _ as e -> e
  | Ok () -> (
      match find_table db machine_table with
      | None ->
          Error
            (classified Other_error
               ("no such table: " ^ machine_table))
      | Some t ->
          map_rows_journal_classified db t
            (function
              | [ Text k; _; created ] when k = id ->
                  [ Text k; Text key; created ]
              | row -> row)
          |> Result.map (fun () -> ()))

let machine_set_key db id key =
  Result.map_error classified_error_to_string
    (machine_set_key_classified db id key)

let machine_delete_classified db id =
  delete_where_classified db machine_table (function
    | Text k :: _ -> k = id | _ -> false)

let machine_delete db id =
  Result.map_error classified_error_to_string
    (machine_delete_classified db id)

(* (id, key option) rows in insertion order *)
let machine_all_classified db =
  Result.map
    (fun rows ->
      List.filter_map
        (function
          | [ Text id; Null; _ ] -> Some (id, None)
          | [ Text id; Text key; _ ] -> Some (id, Some key)
          | _ -> None)
        rows)
    (select_all_classified db machine_table)

let machine_all db =
  match machine_all_classified db with
  | Ok rows -> rows
  | Error _ -> []

let account_state_table = "account_state"

let account_state_columns =
  [ "id"; "active_account_id"; "active_org_id" ]

let account_state_init db =
  match create_table db account_state_table account_state_columns with
  | Ok () -> Ok ()
  | Error _ when find_table db account_state_table <> None -> Ok ()
  | Error _ as e -> e

let account_state_get_classified db =
  Result.map
    (fun rows ->
      List.find_map
        (function
          | [ Int 1L; account; org ] ->
              let text = function Text s -> Some s | _ -> None in
              Some (text account, text org)
          | _ -> None)
        rows)
    (select_all_classified db account_state_table)

let account_state_get db =
  match account_state_get_classified db with
  | Ok v -> v
  | Error _ -> None

let account_state_set_classified db account org =
  let cell = function Some s -> Text s | None -> Null in
  match check_cells_classified [ cell account; cell org ] with
  | Error _ as e -> e
  | Ok () -> (
      match find_table db account_state_table with
      | None ->
          Error
            (classified Other_error
               ("no such table: " ^ account_state_table))
      | Some t -> (
          match materialize_classified t with
          | Error _ as e -> e
          | Ok () ->
          let row = [ Int 1L; cell account; cell org ] in
          if
            List.exists
              (function Int 1L :: _ -> true | _ -> false)
              t.rows
          then begin
            map_rows_journal_classified db t
              (function Int 1L :: _ -> row | r -> r)
            |> Result.map (fun () -> ())
          end
          else insert_classified db account_state_table row))

let account_state_set db account org =
  Result.map_error classified_error_to_string
    (account_state_set_classified db account org)

let account_state_clear_classified db =
  delete_where_classified db account_state_table (fun _ -> true)

let account_state_clear db =
  Result.map_error classified_error_to_string
    (account_state_clear_classified db)

(* FK ON DELETE SET NULL compensation (phase 20): deleting the
   active account nulls account_state.active_account_id (the
   org selection stays, as in sqlite).  True when changed. *)
let account_state_clear_active db account_id =
  match account_state_get db with
  | Some (Some active, org) when active = account_id ->
      Result.map (fun () -> true) (account_state_set db None org)
  | _ -> Ok false

(* Phase 95: the plain form above reads a corrupt /
   missing / unreadable account_state table as "not the
   active account" ([Ok false], indistinguishable from a
   genuine mismatch); the classified twin refuses on the
   classified read and writes nothing. *)
let account_state_clear_active_classified db account_id =
  match account_state_get_classified db with
  | Error _ as e -> e
  | Ok (Some (Some active, org)) when active = account_id ->
      Result.map (fun () -> true)
        (account_state_set_classified db None org)
  | Ok _ -> Ok false

(* ---- permission / event_sequence semantics (phase 5) ----

   permission(id PK, project_id, action, resource, time_created,
   time_updated); FK to project ON DELETE CASCADE enforced at
   the raw row layer since phase 24.
   event_sequence(aggregate_id PK, seq, owner_id): seq -1 is the
   claimed-but-no-event sentinel (latest_seq reports None);
   owner claim/append are single read-modify-writes meant to run
   under Duck_backend's advisory lock, so owner atomicity is not
   degraded versus the sqlite upsert. *)

let permission_table = "permission"

let permission_columns =
  [ "id"; "project_id"; "action"; "resource"; "time_created";
    "time_updated" ]

let permission_init db =
  match create_table db permission_table permission_columns with
  | Ok () -> Ok ()
  | Error _ when find_table db permission_table <> None -> Ok ()
  | Error _ as e -> e

type permission_row = {
  p_id : string;
  p_project_id : string;
  p_action : string;
  p_resource : string;
  p_created : int64;
  p_updated : int64;
}

(* Phase 91: classified twins for the session-content /
   permission / event-sequence domain getters, same pattern
   as phase 88-90: kind at the raise site, historical forms
   swallow exactly as before, missing rows stay [Ok None] /
   [Ok []].  A corrupt session_part table no longer reads as
   an empty message body, a corrupt session_asset as no
   attachments, a corrupt permission table as no granted
   permissions, a corrupt event_sequence as seq reset to
   -1/0 (duplicate seqs on append). *)
let permission_list_classified db project_id =
  let parse rows =
    rows
    |> List.filter_map (function
         | [ Text id; Text project; Text action; Text resource;
             Int created; Int updated ]
           when project = project_id ->
             Some
               { p_id = id; p_project_id = project; p_action = action;
                 p_resource = resource; p_created = created;
                 p_updated = updated }
         | _ -> None)
    |> List.stable_sort (fun a b -> Int64.compare a.p_created b.p_created)
  in
  match
    keyed_rows_classified_opt db permission_table "project_id"
      (Text project_id)
  with
  | Some result -> Result.map parse result
  | None ->
      Result.map parse (select_all_classified db permission_table)

let permission_list db project_id =
  match permission_list_classified db project_id with
  | Ok rows -> rows
  | Error _ -> []

(* Phase 101: classified twins for the permission /
   event_sequence writes (the write side of the phase-91
   getter group).  Seven plain writes answer corrupt / io /
   no-table refusals as indistinguishable bare strings;
   event_sequence_release goes further and swallows the
   read failure into [Ok false] -- a corrupt segment, a
   missing table and a deleted base all read as "not our
   claim", so a caller cannot tell a released claim from an
   unreadable one.  claim/append/upsert probe through the
   swallowing getter too, and are only stopped from
   resetting seq / stealing the claim by [event_sequence_put]
   materializing the table first, again as a bare string
   (append's foreign-owner refusal is the same shape).
   The twins probe through the classified getter and refuse
   on a failed read, writing nothing; kind at the raise
   site, historical message verbatim.  Plain forms keep
   their exact historical behaviour, swallowing included;
   the non-swallowing ones become the twins' string
   wrappers. *)

(* INSERT OR IGNORE: existing id is a no-op *)
let permission_insert_ignore_classified db row =
  match
    check_cells_classified
      [ Text row.p_id; Text row.p_project_id; Text row.p_action;
        Text row.p_resource ]
  with
  | Error _ as e -> e
  | Ok () -> (
      match select_all_classified db permission_table with
      | Error _ as e -> e
      | Ok rows ->
          if List.exists (function Text k :: _ -> k = row.p_id | _ -> false) rows
          then Ok ()
          else
            insert_classified db permission_table
              [ Text row.p_id; Text row.p_project_id; Text row.p_action;
                Text row.p_resource; Int row.p_created; Int row.p_updated ])

let permission_insert_ignore db row =
  Result.map_error classified_error_to_string
    (permission_insert_ignore_classified db row)

let permission_update_classified db ~id ~action ~resource ~now_ms =
  match check_cells_classified [ Text action; Text resource ] with
  | Error _ as e -> e
  | Ok () -> (
      match find_table db permission_table with
      | None ->
          Error (classified Other_error ("no such table: " ^ permission_table))
      | Some t ->
          map_rows_journal_classified db t
            (function
              | [ Text k; project; _; _; created; _ ] when k = id ->
                  [ Text k; project; Text action; Text resource; created;
                    Int now_ms ]
              | row -> row)
          |> Result.map (fun () -> ()))

let permission_update db ~id ~action ~resource ~now_ms =
  Result.map_error classified_error_to_string
    (permission_update_classified db ~id ~action ~resource ~now_ms)

let permission_delete_classified db id =
  delete_where_classified db permission_table (function
    | Text k :: _ -> k = id | _ -> false)

let permission_delete db id =
  Result.map_error classified_error_to_string
    (permission_delete_classified db id)

let event_sequence_table = "event_sequence"
let event_sequence_columns = [ "aggregate_id"; "seq"; "owner_id" ]

let event_sequence_init db =
  match create_table db event_sequence_table event_sequence_columns with
  | Ok () -> Ok ()
  | Error _ when find_table db event_sequence_table <> None -> Ok ()
  | Error _ as e -> e

let event_sequence_get_classified db aggregate_id =
  let find rows =
    List.find_map
      (function
        | [ Text k; Int seq; owner ] when k = aggregate_id ->
            Some
              ( Int64.to_int seq,
                match owner with Text s -> Some s | _ -> None )
        | _ -> None)
      rows
  in
  match
    keyed_rows_classified_opt db event_sequence_table "aggregate_id"
      (Text aggregate_id)
  with
  | Some result -> Result.map find result
  | None ->
      Result.map find
        (select_all_classified db event_sequence_table)

let event_sequence_get db aggregate_id =
  match event_sequence_get_classified db aggregate_id with
  | Ok v -> v
  | Error _ -> None

let event_sequence_put_classified db aggregate_id seq owner =
  match find_table db event_sequence_table with
  | None ->
      Error
        (classified Other_error ("no such table: " ^ event_sequence_table))
  | Some t -> (
      match materialize_classified t with
      | Error _ as e -> e
      | Ok () ->
      let row =
        [ Text aggregate_id; Int (Int64.of_int seq);
          (match owner with Some s -> Text s | None -> Null) ]
      in
      if
        List.exists
          (function Text k :: _ -> k = aggregate_id | _ -> false)
          t.rows
      then begin
        map_rows_journal_classified db t
          (function Text k :: _ when k = aggregate_id -> row | r -> r)
        |> Result.map (fun () -> ())
      end
      else insert_classified db event_sequence_table row)

let event_sequence_put db aggregate_id seq owner =
  Result.map_error classified_error_to_string
    (event_sequence_put_classified db aggregate_id seq owner)

(* Atomic owner claim: succeeds iff unclaimed, ownerless, or
   already ours.  Caller holds the backend lock. *)
let event_sequence_claim db aggregate_id owner =
  match check_cells [ Text aggregate_id; Text owner ] with
  | Error _ as e -> e
  | Ok () -> (
      match event_sequence_get db aggregate_id with
      | None ->
          Result.map (fun () -> true)
            (event_sequence_put db aggregate_id (-1) (Some owner))
      | Some (seq, None) ->
          Result.map (fun () -> true)
            (event_sequence_put db aggregate_id seq (Some owner))
      | Some (_, Some current) -> Ok (current = owner))

let event_sequence_release db aggregate_id owner =
  match event_sequence_get db aggregate_id with
  | Some (seq, Some current) when current = owner ->
      Result.map (fun () -> true)
        (event_sequence_put db aggregate_id seq None)
  | _ -> Ok false

(* Atomic seq advance (first event seq 0).  With [owner], a
   foreign owner blocks the advance (Error, seq unchanged);
   ownerless rows adopt the owner.  Without [owner] the stored
   owner is preserved, mirroring the sqlite upsert. *)
let event_sequence_append db aggregate_id owner =
  match
    check_cells
      (Text aggregate_id
       :: (match owner with Some s -> [ Text s ] | None -> []))
  with
  | Error _ as e -> e
  | Ok () -> (
      match event_sequence_get db aggregate_id with
      | None ->
          Result.map (fun () -> 0)
            (event_sequence_put db aggregate_id 0 owner)
      | Some (_, Some current) when owner <> None && owner <> Some current ->
          Error ("event_sequence owned by " ^ current)
      | Some (seq, current) ->
          let next = seq + 1 in
          let owner' = match owner with Some _ -> owner | None -> current in
          Result.map (fun () -> next)
            (event_sequence_put db aggregate_id next owner'))

(* v1 migration upsert: set/raise seq, clear owner. *)
let event_sequence_upsert db aggregate_id seq ~only_raise =
  let seq' =
    match event_sequence_get db aggregate_id with
    | Some (current, _) when only_raise -> max current seq
    | _ -> seq
  in
  event_sequence_put db aggregate_id seq' None

(* Phase 101 twins for the four read-modify-writes above:
   same decisions, but the probe is the classified getter,
   so a failed read refuses (writing nothing) instead of
   reading as unclaimed / seq-reset / not-ours.  Append's
   foreign-owner refusal is [Other_error] with the
   historical message, now distinguishable from corrupt. *)
let event_sequence_claim_classified db aggregate_id owner =
  match check_cells_classified [ Text aggregate_id; Text owner ] with
  | Error _ as e -> e
  | Ok () -> (
      match event_sequence_get_classified db aggregate_id with
      | Error _ as e -> e
      | Ok None ->
          Result.map (fun () -> true)
            (event_sequence_put_classified db aggregate_id (-1) (Some owner))
      | Ok (Some (seq, None)) ->
          Result.map (fun () -> true)
            (event_sequence_put_classified db aggregate_id seq (Some owner))
      | Ok (Some (_, Some current)) -> Ok (current = owner))

let event_sequence_release_classified db aggregate_id owner =
  match event_sequence_get_classified db aggregate_id with
  | Error _ as e -> e
  | Ok (Some (seq, Some current)) when current = owner ->
      Result.map (fun () -> true)
        (event_sequence_put_classified db aggregate_id seq None)
  | Ok _ -> Ok false

let event_sequence_append_classified db aggregate_id owner =
  match
    check_cells_classified
      (Text aggregate_id
       :: (match owner with Some s -> [ Text s ] | None -> []))
  with
  | Error _ as e -> e
  | Ok () -> (
      match event_sequence_get_classified db aggregate_id with
      | Error _ as e -> e
      | Ok None ->
          Result.map (fun () -> 0)
            (event_sequence_put_classified db aggregate_id 0 owner)
      | Ok (Some (_, Some current))
        when owner <> None && owner <> Some current ->
          Error
            (classified Other_error ("event_sequence owned by " ^ current))
      | Ok (Some (seq, current)) ->
          let next = seq + 1 in
          let owner' = match owner with Some _ -> owner | None -> current in
          Result.map (fun () -> next)
            (event_sequence_put_classified db aggregate_id next owner'))

let event_sequence_upsert_classified db aggregate_id seq ~only_raise =
  match event_sequence_get_classified db aggregate_id with
  | Error _ as e -> e
  | Ok current ->
      let seq' =
        match current with
        | Some (cur, _) when only_raise -> max cur seq
        | _ -> seq
      in
      event_sequence_put_classified db aggregate_id seq' None

(* ---- session_message semantics (phase 6) ----

   Shape mirrors sqlite_store schema: session_message(id PK,
   session_id, type, seq, time_created, time_updated, data).
   The FK to session_v2(id) ON DELETE CASCADE is enforced at
   the raw row layer since phase 24: deleting a session row
   cascades its messages (orphans remain possible only via
   FK-suspended import of pre-enforcement data).  Unique (session_id, seq) and
   id uniqueness are enforced.  [data] is the message JSON
   envelope: since phase 17 assistant parts split into
   session_part rows exactly like sqlite (envelope keeps
   content: []); pre-phase-17 duck rows carry parts inline in
   [data] with no part rows, and decode merges part rows
   ahead of any inline content so both shapes read back. *)

let session_message_table = "session_message"

let session_message_columns =
  [ "id"; "session_id"; "type"; "seq"; "time_created"; "time_updated";
    "data" ]

let session_message_init db =
  match create_table db session_message_table session_message_columns with
  | Ok () -> Ok ()
  | Error _ when find_table db session_message_table <> None -> Ok ()
  | Error _ as e -> e

type session_message_row = {
  sm_id : string;
  sm_session_id : string;
  sm_type : string;
  sm_seq : int;
  sm_created : int64;
  sm_updated : int64;
  sm_data : string;
}

let session_message_row_of_cells = function
  | [ Text id; Text session_id; Text type_; Int seq; Int created;
      Int updated; Text data ] ->
      Some
        { sm_id = id; sm_session_id = session_id; sm_type = type_;
          sm_seq = Int64.to_int seq; sm_created = created;
          sm_updated = updated; sm_data = data }
  | _ -> None

let session_message_cells row =
  [ Text row.sm_id; Text row.sm_session_id; Text row.sm_type;
    Int (Int64.of_int row.sm_seq); Int row.sm_created;
    Int row.sm_updated; Text row.sm_data ]

(* Phase 88: core domain getters classified
   (session_message / session_v2 / project / account /
   control_account).  The historical forms swallow every
   failure as missing/empty/false, so a corrupt or
   unreadable table answers exactly like no data; the
   classified twins surface the kind (corrupt/io/other,
   incl. no such table) and the historical forms keep
   swallowing exactly as before.  Missing rows stay
   [Ok None] / [Ok []] / [Ok false]. *)
let session_message_all_classified db =
  Result.map
    (List.filter_map session_message_row_of_cells)
    (select_all_classified db session_message_table)

let session_message_all db =
  match session_message_all_classified db with
  | Ok rows -> rows
  | Error _ -> []

let session_message_index db =
  match db.sm_index with
  | Some index -> index
  | None ->
      let by_id = Hashtbl.create 1024 in
      let max_seq = Hashtbl.create 64 in
      List.iter
        (fun r ->
          Hashtbl.replace by_id r.sm_id (session_message_cells r);
          let cur =
            Option.value (Hashtbl.find_opt max_seq r.sm_session_id)
              ~default:(-1)
          in
          if r.sm_seq > cur then
            Hashtbl.replace max_seq r.sm_session_id r.sm_seq)
        (session_message_all db);
      let index = (by_id, max_seq) in
      db.sm_index <- Some index;
      index

let session_message_index_add db row =
  match db.sm_index with
  | None -> ()
  | Some (by_id, max_seq) ->
      Hashtbl.replace by_id row.sm_id (session_message_cells row);
      let cur =
        Option.value (Hashtbl.find_opt max_seq row.sm_session_id)
          ~default:(-1)
      in
      if row.sm_seq > cur then
        Hashtbl.replace max_seq row.sm_session_id row.sm_seq

let session_message_get_gen db id ~cache_empty_on_error =
  match db.sm_index with
  | Some (by_id, _) ->
      Ok
        (match Hashtbl.find_opt by_id id with
         | Some cells -> session_message_row_of_cells cells
         | None -> None)
  | None -> (
      (* phase 42: probe by id instead of building the
         full-table index; last parseable row wins, as the
         index's [Hashtbl.replace] build defined *)
      match
        keyed_rows_classified_opt db session_message_table "id"
          (Text id)
      with
      | Some result ->
          Result.map
            (List.fold_left
               (fun acc cells ->
                 match session_message_row_of_cells cells with
                 | Some _ as r -> r
                 | None -> acc)
               None)
            result
      | None -> (
          (* build the index from the classified scan; on
             error nothing is cached, so a later retry can
             still see the table (the historical scan
             cached the empty index) *)
          match session_message_all_classified db with
          | Error _ as e ->
              if cache_empty_on_error then
                db.sm_index <-
                  Some (Hashtbl.create 1024, Hashtbl.create 64);
              e
          | Ok rows ->
              let by_id = Hashtbl.create 1024 in
              let max_seq = Hashtbl.create 64 in
              List.iter
                (fun r ->
                  Hashtbl.replace by_id r.sm_id
                    (session_message_cells r);
                  let cur =
                    Option.value
                      (Hashtbl.find_opt max_seq r.sm_session_id)
                      ~default:(-1)
                  in
                  if r.sm_seq > cur then
                    Hashtbl.replace max_seq r.sm_session_id r.sm_seq)
                rows;
              db.sm_index <- Some (by_id, max_seq);
              Ok
                (match Hashtbl.find_opt by_id id with
                 | Some cells -> session_message_row_of_cells cells
                 | None -> None)))

let session_message_get_classified db id =
  session_message_get_gen db id ~cache_empty_on_error:false

let session_message_get db id =
  match
    session_message_get_gen db id ~cache_empty_on_error:true
  with
  | Ok v -> v
  | Error _ -> None

let session_message_seq_of db session_id id =
  match session_message_get db id with
  | Some r when r.sm_session_id = session_id -> Some r.sm_seq
  | _ -> None

(* Rows of one session in seq order; [desc] reverses, [type_]
   filters, [limit] truncates after ordering (sqlite semantics). *)
let session_message_list_classified db session_id ?(desc = false)
    ?limit ?type_ () =
  Result.map
    (fun rows ->
      let rows =
        rows
        |> List.filter (fun r ->
               r.sm_session_id = session_id
               && (match type_ with
                   | None -> true
                   | Some t -> r.sm_type = t))
        |> List.stable_sort (fun a b -> compare a.sm_seq b.sm_seq)
      in
      let rows = if desc then List.rev rows else rows in
      match limit with
      | None -> rows
      | Some n ->
          let rec take n = function
            | [] -> []
            | _ :: _ when n <= 0 -> []
            | x :: rest -> x :: take (n - 1) rest
          in
          take n rows)
    (keyed_list_classified db session_message_table "session_id"
       (Text session_id) session_message_row_of_cells (fun () ->
         scan_list_by_classified db session_message_table
           "session_id" session_id session_message_row_of_cells))

let session_message_list db session_id ?desc ?limit ?type_ () =
  match
    session_message_list_classified db session_id ?desc ?limit
      ?type_ ()
  with
  | Ok rows -> rows
  | Error _ -> []

(* Append with seq = max(seq)+1 for the session (first is 0),
   mirroring append_message.  Duplicate id is an honest error. *)
let session_message_append db ~id ~session_id ~type_ ~created ~data =
  match check_cells [ Text id; Text session_id; Text type_; Text data ] with
  | Error _ as e -> e
  | Ok () -> (
      (* phase 42: when the covering segments are there and
         the full-table index is not built, answer the
         duplicate-id and max-seq questions from metadata
         (shape-checked, so malformed rows count exactly as
         the index build counted them: not at all) instead
         of materializing every message on a cold append *)
      let meta_shape = function
        | [ Meta_text_len _; Meta_text_len _; Meta_text_len _;
            Meta_int seq; Meta_int _; Meta_int _; Meta_text_len _ ] ->
            Some seq
        | _ -> None
      in
      let via_meta =
        if db.sm_index <> None then None
        else
          match
            ( keyed_meta_opt db session_message_table "id" (Text id),
              keyed_meta_opt db session_message_table "session_id"
                (Text session_id) )
          with
          | Some (Ok dup), Some (Ok mine) ->
              let exists =
                List.exists
                  (fun m -> meta_shape m.meta_cells <> None)
                  dup
              in
              let max_seq =
                List.fold_left
                  (fun acc m ->
                    match meta_shape m.meta_cells with
                    | Some seq -> max acc (Int64.to_int seq)
                    | None -> acc)
                  (-1) mine
              in
              Some (exists, max_seq)
          | _ -> None
      in
      let exists, max_seq =
        match via_meta with
        | Some pair -> pair
        | None ->
            let by_id, max_seq = session_message_index db in
            ( Hashtbl.mem by_id id,
              Option.value (Hashtbl.find_opt max_seq session_id)
                ~default:(-1) )
      in
      if exists then Error ("session_message id exists: " ^ id)
      else
        let seq = max_seq + 1 in
        let row =
          { sm_id = id; sm_session_id = session_id; sm_type = type_;
            sm_seq = seq; sm_created = created; sm_updated = created;
            sm_data = data }
        in
        match insert db session_message_table (session_message_cells row) with
        | Ok () ->
            session_message_index_add db row;
            Ok seq
        | Error _ as e -> e)

(* Insert at an explicit seq (save_session rewrite); duplicate
   id or (session_id, seq) is an honest error. *)
let session_message_insert db row =
  match
    check_cells
      [ Text row.sm_id; Text row.sm_session_id; Text row.sm_type;
        Text row.sm_data ]
  with
  | Error _ as e -> e
  | Ok () ->
      let by_id, _ = session_message_index db in
      if Hashtbl.mem by_id row.sm_id then
        Error ("session_message id exists: " ^ row.sm_id)
      else if
        List.exists
          (fun r ->
            r.sm_session_id = row.sm_session_id && r.sm_seq = row.sm_seq)
          (session_message_all db)
      then Error "session_message (session_id, seq) exists"
      else
        match insert db session_message_table (session_message_cells row) with
        | Ok () ->
            session_message_index_add db row;
            Ok ()
        | Error _ as e -> e

(* Phase 98: classified twins for the session_message
   domain writes.  Two plain writes swallow their internal
   reads and act on the empty answer: [session_message_insert]
   builds its duplicate checks on the swallowing index/scan,
   so on a corrupt message segment it blind-inserts a
   duplicate id and a duplicate (session_id, seq) row
   (200 -> 202 in the phase-98 fixture);
   [session_message_append] is defended by the covering-meta
   path when both index segments are persisted, but with no
   meta path (no declared/persisted index) its fallback index
   build swallows the same corruption and appends a duplicate
   id at seq 0 -- a seq reset.  The twins refuse on the
   classified internal reads (kind at the raise site,
   historical message verbatim) and write nothing; the plain
   append/insert keep their exact historical behaviour,
   swallowing included -- the twins are the safe shape.  The
   remaining four writes did not swallow; their plain forms
   become string wrappers over the twins below.  Note the
   append twin keeps the meta path's phase-29 visibility:
   covering metadata does not read row bytes, so row
   corruption under a persisted index segment stays invisible
   to append (exactly as plain), while insert's scan refuses
   it. *)

(* Classified index build: like [session_message_index] but a
   failed scan refuses and caches nothing, so a later retry
   can still see the table. *)
let session_message_index_classified db =
  match db.sm_index with
  | Some index -> Ok index
  | None -> (
      match session_message_all_classified db with
      | Error _ as e -> e
      | Ok rows ->
          let by_id = Hashtbl.create 1024 in
          let max_seq = Hashtbl.create 64 in
          List.iter
            (fun r ->
              Hashtbl.replace by_id r.sm_id
                (session_message_cells r);
              let cur =
                Option.value
                  (Hashtbl.find_opt max_seq r.sm_session_id)
                  ~default:(-1)
              in
              if r.sm_seq > cur then
                Hashtbl.replace max_seq r.sm_session_id r.sm_seq)
            rows;
          let index = (by_id, max_seq) in
          db.sm_index <- Some index;
          Ok index)

let session_message_append_classified db ~id ~session_id ~type_
    ~created ~data =
  match
    check_cells_classified
      [ Text id; Text session_id; Text type_; Text data ]
  with
  | Error _ as e -> e
  | Ok () -> (
      let meta_shape = function
        | [ Meta_text_len _; Meta_text_len _; Meta_text_len _;
            Meta_int seq; Meta_int _; Meta_int _; Meta_text_len _ ]
          ->
            Some seq
        | _ -> None
      in
      (* Same probe order as plain append, but a meta error
         refuses instead of falling through to the swallowing
         index build, and the scan fallback is the classified
         index build. *)
      let probe =
        if db.sm_index <> None then
          match session_message_index_classified db with
          | Error _ as e -> e
          | Ok (by_id, max_seq) ->
              Ok
                ( Hashtbl.mem by_id id,
                  Option.value
                    (Hashtbl.find_opt max_seq session_id)
                    ~default:(-1) )
        else
          match
            ( keyed_meta_classified_opt db session_message_table
                "id" (Text id),
              keyed_meta_classified_opt db session_message_table
                "session_id" (Text session_id) )
          with
          | Some (Error _ as e), _ -> e
          | _, Some (Error _ as e) -> e
          | Some (Ok dup), Some (Ok mine) ->
              let exists =
                List.exists
                  (fun m -> meta_shape m.meta_cells <> None)
                  dup
              in
              let max_seq =
                List.fold_left
                  (fun acc m ->
                    match meta_shape m.meta_cells with
                    | Some seq -> max acc (Int64.to_int seq)
                    | None -> acc)
                  (-1) mine
              in
              Ok (exists, max_seq)
          | _ -> (
              match session_message_index_classified db with
              | Error _ as e -> e
              | Ok (by_id, max_seq) ->
                  Ok
                    ( Hashtbl.mem by_id id,
                      Option.value
                        (Hashtbl.find_opt max_seq session_id)
                        ~default:(-1) ))
      in
      match probe with
      | Error _ as e -> e
      | Ok (true, _) ->
          Error
            (classified Other_error
               ("session_message id exists: " ^ id))
      | Ok (false, max_seq) ->
          let seq = max_seq + 1 in
          let row =
            { sm_id = id; sm_session_id = session_id;
              sm_type = type_; sm_seq = seq; sm_created = created;
              sm_updated = created; sm_data = data }
          in
          match
            insert_classified db session_message_table
              (session_message_cells row)
          with
          | Ok () ->
              session_message_index_add db row;
              Ok seq
          | Error _ as e -> e)

let session_message_insert_classified db row =
  match
    check_cells_classified
      [ Text row.sm_id; Text row.sm_session_id; Text row.sm_type;
        Text row.sm_data ]
  with
  | Error _ as e -> e
  | Ok () -> (
      (* One classified scan answers both duplicate checks;
         plain insert split them across the swallowing index
         and the swallowing scan. *)
      match session_message_all_classified db with
      | Error _ as e -> e
      | Ok rows ->
          if List.exists (fun r -> r.sm_id = row.sm_id) rows then
            Error
              (classified Other_error
                 ("session_message id exists: " ^ row.sm_id))
          else if
            List.exists
              (fun r ->
                r.sm_session_id = row.sm_session_id
                && r.sm_seq = row.sm_seq)
              rows
          then
            Error
              (classified Other_error
                 "session_message (session_id, seq) exists")
          else
            match
              insert_classified db session_message_table
                (session_message_cells row)
            with
            | Ok () ->
                session_message_index_add db row;
                Ok ()
            | Error _ as e -> e)

(* Insert without duplicate scans; caller has pre-validated id
   and (session_id, seq) uniqueness (save_session rewrite). *)
let session_message_insert_unchecked_classified db row =
  match
    check_cells_classified
      [ Text row.sm_id; Text row.sm_session_id; Text row.sm_type;
        Text row.sm_data ]
  with
  | Error _ as e -> e
  | Ok () -> (
      match
        insert_classified db session_message_table
          (session_message_cells row)
      with
      | Ok () ->
          session_message_index_add db row;
          Ok ()
      | Error _ as e -> e)

let session_message_insert_unchecked db row =
  Result.map_error classified_error_to_string
    (session_message_insert_unchecked_classified db row)

(* UPDATE type/time_updated/data WHERE id AND session_id;
   false when no such row (sqlite update_message semantics). *)
let session_message_update_classified db ~session_id ~id ~type_
    ~updated ~data =
  match check_cells_classified [ Text type_; Text data ] with
  | Error _ as e -> e
  | Ok () -> (
      match find_table db session_message_table with
      | None ->
          Error
            (classified Other_error
               ("no such table: " ^ session_message_table))
      | Some t ->
          let found = ref false in
          match
            map_rows_journal_classified db t
              (fun cells ->
                match session_message_row_of_cells cells with
                | Some r
                  when r.sm_id = id && r.sm_session_id = session_id ->
                    found := true;
                    session_message_cells
                      { r with sm_type = type_; sm_updated = updated;
                               sm_data = data }
                | _ -> cells)
          with
          | Error _ as e -> e
          | Ok () ->
              if !found then db.sm_index <- None;
              Ok !found)

let session_message_update db ~session_id ~id ~type_ ~updated ~data =
  Result.map_error classified_error_to_string
    (session_message_update_classified db ~session_id ~id ~type_
       ~updated ~data)

let session_message_delete_classified db id =
  db.sm_index <- None;
  Result.map (fun n -> n > 0)
    (delete_where_classified db session_message_table (function
      | Text k :: _ -> k = id | _ -> false))

let session_message_delete db id =
  Result.map_error classified_error_to_string
    (session_message_delete_classified db id)

let session_message_delete_session_classified db session_id =
  db.sm_index <- None;
  delete_where_classified db session_message_table (function
    | _ :: Text s :: _ -> s = session_id | _ -> false)

let session_message_delete_session db session_id =
  Result.map_error classified_error_to_string
    (session_message_delete_session_classified db session_id)

(* ---- session_v2 semantics (phase 8) ----

   Full 37-column row as cells, column order = sqlite_store
   [session_columns].  cost (real) is stored as Text "%g", the
   same rendering the sqlite path writes; readers parse it back.
   FK to project is enforced at the raw row layer since
   phase 24; the session_search FTS triggers are not seen on
   the duck side (the duck search index reads rows directly). *)

let session_v2_table = "session_v2"

let session_v2_columns =
  [ "id"; "project_id"; "workspace_id"; "parent_id"; "fork_session_id";
    "fork_boundary"; "slug"; "directory"; "path"; "title"; "version";
    "share_url"; "summary_additions"; "summary_deletions"; "summary_files";
    "summary_diffs"; "metadata"; "cost"; "tokens_input"; "tokens_output";
    "tokens_reasoning"; "tokens_cache_read"; "tokens_cache_write"; "revert";
    "permission"; "agent"; "model"; "time_created"; "time_updated";
    "time_busy"; "time_idle"; "time_viewed"; "idle_outcome";
    "time_compacting"; "time_archived"; "time_suspended"; "resume_attempts" ]

let session_v2_init db =
  match create_table db session_v2_table session_v2_columns with
  | Ok () -> Ok ()
  | Error _ when find_table db session_v2_table <> None -> Ok ()
  | Error _ as e -> e

let session_v2_id_of = function Text id :: _ -> Some id | _ -> None

let session_v2_all_classified db =
  Result.map
    (List.filter (fun r -> List.length r = 37))
    (select_all_classified db session_v2_table)

let session_v2_all db =
  match session_v2_all_classified db with
  | Ok rows -> rows
  | Error _ -> []

let session_v2_get_classified db id =
  keyed_first_classified db session_v2_table "id" (Text id)
    (fun r ->
      if List.length r = 37 && session_v2_id_of r = Some id then Some r
      else None)
    (fun () ->
      Result.map
        (List.find_opt (fun r -> session_v2_id_of r = Some id))
        (session_v2_all_classified db))

let session_v2_get db id =
  match session_v2_get_classified db id with
  | Ok v -> v
  | Error _ -> None

(* phase 42: existence from covering metadata when the
   segment is there (37-cell shape, as [session_v2_all]
   defines it), without fetching the 37-column row.
   Phase 88: the classified twin keeps the meta path's
   kind; note the covering meta path does not read row
   bytes, so row corruption stays invisible there
   (phase-29 visibility, unchanged). *)
let session_v2_exists_classified db id =
  match
    keyed_meta_classified_opt db session_v2_table "id" (Text id)
  with
  | Some result ->
      Result.map
        (List.exists (fun m -> List.length m.meta_cells = 37))
        result
  | None ->
      Result.map (fun v -> v <> None)
        (session_v2_get_classified db id)

let session_v2_exists db id =
  match session_v2_exists_classified db id with
  | Ok v -> v
  | Error _ -> false

(* Insert or replace by id, preserving row position on replace. *)
let session_v2_upsert db cells =
  if List.length cells <> 37 then Error "session_v2 column count mismatch"
  else
    match session_v2_id_of cells with
    | None -> Error "session_v2 id must be text"
    | Some id -> (
        match check_cells cells with
        | Error _ as e -> e
        | Ok () -> (
            match find_table db session_v2_table with
            | None -> Error ("no such table: " ^ session_v2_table)
            | Some t ->
                if session_v2_exists db id then begin
                  map_rows_journal db t
                    (fun row ->
                      if session_v2_id_of row = Some id then cells else row)
                  |> Result.map (fun () -> ())
                end
                else insert db session_v2_table cells))

(* Phase 99: classified twins for the session_v2 writes.
   The plain upsert probes existence through the swallowing
   [session_v2_exists]: with no persisted index segment a
   corrupt session segment reads as "no such id" and the
   upsert blind-inserts a duplicate id row; the plain touch
   reads through the swallowing getter and answers [Ok false]
   for a row that exists (also on a missing table / deleted
   base).  The twins probe through the classified
   exists/getter and refuse on a failed read, writing
   nothing; kind at the raise site, historical message
   verbatim.  The plain upsert/touch keep their exact
   historical behaviour, swallowing included; delete (no
   swallow) becomes the twin's string wrapper.  Note the
   upsert twin keeps the meta path's phase-29 visibility:
   covering metadata answers existence without reading row
   bytes, so on a corrupt segment with a persisted index the
   refusal surfaces from the map-rows materialize instead. *)
let session_v2_upsert_classified db cells =
  if List.length cells <> 37 then
    Error (classified Other_error "session_v2 column count mismatch")
  else
    match session_v2_id_of cells with
    | None -> Error (classified Other_error "session_v2 id must be text")
    | Some id -> (
        match check_cells_classified cells with
        | Error _ as e -> e
        | Ok () -> (
            match find_table db session_v2_table with
            | None ->
                Error
                  (classified Other_error
                     ("no such table: " ^ session_v2_table))
            | Some t -> (
                match session_v2_exists_classified db id with
                | Error _ as e -> e
                | Ok true ->
                    map_rows_journal_classified db t
                      (fun row ->
                        if session_v2_id_of row = Some id then cells
                        else row)
                    |> Result.map (fun () -> ())
                | Ok false -> insert_classified db session_v2_table cells)))

let session_v2_delete_classified db id =
  Result.map (fun n -> n > 0)
    (delete_where_classified db session_v2_table (fun row ->
         session_v2_id_of row = Some id))

let session_v2_delete db id =
  Result.map_error classified_error_to_string
    (session_v2_delete_classified db id)

(* UPDATE time_updated WHERE id; false when no such row. *)
let session_v2_touch db id now_ms =
  match session_v2_get db id with
  | None -> Ok false
  | Some row ->
      let cells =
        List.mapi (fun i c -> if i = 28 then Int now_ms else c) row
      in
      Result.map (fun () -> true) (session_v2_upsert db cells)

let session_v2_touch_classified db id now_ms =
  match session_v2_get_classified db id with
  | Error _ as e -> e
  | Ok None -> Ok false
  | Ok (Some row) ->
      let cells =
        List.mapi (fun i c -> if i = 28 then Int now_ms else c) row
      in
      Result.map (fun () -> true) (session_v2_upsert_classified db cells)

(* ---- project / workspace semantics (phase 10) ----

   project: 14 columns, column order = sqlite_store schema.
   FK referrers (permission/project_directory/session_v2/
   worktree/env_secret ON DELETE CASCADE) are enforced at the
   raw row layer since phase 24: deleting a project row here
   cascades them (recursively through session_v2).  workspace: 5 columns, no FK in the
   current schema; no OCaml caller reads or writes it yet (only
   schema/migrations), so lib/workspace_store.ml is the wiring
   point, like account_state in phase 4. *)

let project_table = "project"

let project_columns =
  [ "id"; "worktree"; "vcs"; "name"; "icon_url"; "icon_url_override";
    "icon_color"; "time_created"; "time_updated"; "time_initialized";
    "time_active"; "time_archived"; "sandboxes"; "commands" ]

let project_init db =
  match create_table db project_table project_columns with
  | Ok () -> Ok ()
  | Error _ when find_table db project_table <> None -> Ok ()
  | Error _ as e -> e

type project_row = {
  pr_id : string;
  pr_worktree : string;
  pr_vcs : string option;
  pr_name : string option;
  pr_icon_url : string option;
  pr_icon_url_override : string option;
  pr_icon_color : string option;
  pr_created : int64;
  pr_updated : int64;
  pr_initialized : int64 option;
  pr_active : int64;
  pr_archived : int64 option;
  pr_sandboxes : string;
  pr_commands : string option;
}

let project_cells r =
  let text = function Some s -> Text s | None -> Null in
  let int = function Some n -> Int n | None -> Null in
  [ Text r.pr_id; Text r.pr_worktree; text r.pr_vcs; text r.pr_name;
    text r.pr_icon_url; text r.pr_icon_url_override;
    text r.pr_icon_color; Int r.pr_created; Int r.pr_updated;
    int r.pr_initialized; Int r.pr_active; int r.pr_archived;
    Text r.pr_sandboxes; text r.pr_commands ]

let project_row_of_cells = function
  | [ Text id; Text worktree; vcs; name; icon_url; icon_override;
      icon_color; Int created; Int updated; initialized; Int active;
      archived; Text sandboxes; commands ] ->
      let text = function Text s -> Some s | _ -> None in
      let int = function Int n -> Some n | _ -> None in
      Some
        { pr_id = id; pr_worktree = worktree; pr_vcs = text vcs;
          pr_name = text name; pr_icon_url = text icon_url;
          pr_icon_url_override = text icon_override;
          pr_icon_color = text icon_color; pr_created = created;
          pr_updated = updated; pr_initialized = int initialized;
          pr_active = active; pr_archived = int archived;
          pr_sandboxes = sandboxes; pr_commands = text commands }
  | _ -> None

let project_all_classified db =
  Result.map
    (List.filter_map project_row_of_cells)
    (select_all_classified db project_table)

let project_all db =
  match project_all_classified db with
  | Ok rows -> rows
  | Error _ -> []

let project_get_classified db id =
  keyed_first_classified db project_table "id" (Text id)
    (fun cells ->
      match project_row_of_cells cells with
      | Some r when r.pr_id = id -> Some r
      | _ -> None)
    (fun () ->
      Result.map
        (List.find_opt (fun r -> r.pr_id = id))
        (project_all_classified db))

let project_get db id =
  match project_get_classified db id with
  | Ok v -> v
  | Error _ -> None

(* INSERT OR IGNORE by id: existing row is a no-op. *)
let project_insert_ignore db row =
  match check_cells (project_cells row) with
  | Error _ as e -> e
  | Ok () ->
      if project_get db row.pr_id <> None then Ok ()
      else insert db project_table (project_cells row)

(* sqlite_store upsert_project: insert with sandboxes "[]",
   time_active = now; on conflict update vcs and time_updated
   only (worktree/name keep the first write). *)
let project_upsert db ~id ~worktree ~vcs ~name ~now_ms =
  match
    check_cells
      [ Text id; Text worktree;
        (match vcs with Some s -> Text s | None -> Null);
        (match name with Some s -> Text s | None -> Null) ]
  with
  | Error _ as e -> e
  | Ok () -> (
      match find_table db project_table with
      | None -> Error ("no such table: " ^ project_table)
      | Some t ->
          if project_get db id <> None then begin
            map_rows_journal db t (fun row ->
                match project_row_of_cells row with
                | Some r when r.pr_id = id ->
                    project_cells
                      { r with pr_vcs = vcs; pr_updated = now_ms }
                | _ -> row)
            |> Result.map (fun () -> ())
          end
          else
            insert db project_table
              (project_cells
                 { pr_id = id; pr_worktree = worktree; pr_vcs = vcs;
                   pr_name = name; pr_icon_url = None;
                   pr_icon_url_override = None; pr_icon_color = None;
                   pr_created = now_ms; pr_updated = now_ms;
                   pr_initialized = None; pr_active = now_ms;
                   pr_archived = None; pr_sandboxes = "[]";
                   pr_commands = None }))

(* INSERT OR IGNORE (id, worktree, sandboxes, time_created,
   time_updated) parent-row ensure used before FK writes;
   time_active takes the schema DEFAULT 0. *)
let project_ensure db ~id ~worktree ~now_ms =
  project_insert_ignore db
    { pr_id = id; pr_worktree = worktree; pr_vcs = None;
      pr_name = None; pr_icon_url = None; pr_icon_url_override = None;
      pr_icon_color = None; pr_created = now_ms; pr_updated = now_ms;
      pr_initialized = None; pr_active = 0L; pr_archived = None;
      pr_sandboxes = "[]"; pr_commands = None }

(* Phase 99: classified twins for the project writes.  The
   plain insert_ignore/upsert/ensure probe through the
   swallowing [project_get]: on a corrupt project segment (or
   a deleted base file) an existing id reads as absent and
   each blind-inserts a duplicate id row, resetting
   time_created/time_active.  The twins probe through
   [project_get_classified] and refuse on a failed read,
   writing nothing; kind at the raise site, historical
   message verbatim.  The plain forms keep their exact
   historical behaviour, swallowing included; delete (no
   swallow) becomes the twin's string wrapper. *)
let project_insert_ignore_classified db row =
  match check_cells_classified (project_cells row) with
  | Error _ as e -> e
  | Ok () -> (
      match project_get_classified db row.pr_id with
      | Error _ as e -> e
      | Ok (Some _) -> Ok ()
      | Ok None -> insert_classified db project_table (project_cells row))

let project_upsert_classified db ~id ~worktree ~vcs ~name ~now_ms =
  match
    check_cells_classified
      [ Text id; Text worktree;
        (match vcs with Some s -> Text s | None -> Null);
        (match name with Some s -> Text s | None -> Null) ]
  with
  | Error _ as e -> e
  | Ok () -> (
      match find_table db project_table with
      | None ->
          Error (classified Other_error ("no such table: " ^ project_table))
      | Some t -> (
          match project_get_classified db id with
          | Error _ as e -> e
          | Ok (Some _) ->
              map_rows_journal_classified db t (fun row ->
                  match project_row_of_cells row with
                  | Some r when r.pr_id = id ->
                      project_cells
                        { r with pr_vcs = vcs; pr_updated = now_ms }
                  | _ -> row)
              |> Result.map (fun () -> ())
          | Ok None ->
              insert_classified db project_table
                (project_cells
                   { pr_id = id; pr_worktree = worktree; pr_vcs = vcs;
                     pr_name = name; pr_icon_url = None;
                     pr_icon_url_override = None; pr_icon_color = None;
                     pr_created = now_ms; pr_updated = now_ms;
                     pr_initialized = None; pr_active = now_ms;
                     pr_archived = None; pr_sandboxes = "[]";
                     pr_commands = None })))

let project_ensure_classified db ~id ~worktree ~now_ms =
  project_insert_ignore_classified db
    { pr_id = id; pr_worktree = worktree; pr_vcs = None;
      pr_name = None; pr_icon_url = None; pr_icon_url_override = None;
      pr_icon_color = None; pr_created = now_ms; pr_updated = now_ms;
      pr_initialized = None; pr_active = 0L; pr_archived = None;
      pr_sandboxes = "[]"; pr_commands = None }

let project_delete_classified db id =
  Result.map (fun n -> n > 0)
    (delete_where_classified db project_table (fun row ->
         match row with Text k :: _ -> k = id | _ -> false))

let project_delete db id =
  Result.map_error classified_error_to_string
    (project_delete_classified db id)

let workspace_table = "workspace"

let workspace_columns =
  [ "id"; "provider"; "binding"; "created_at"; "last_used_at" ]

let workspace_init db =
  match create_table db workspace_table workspace_columns with
  | Ok () -> Ok ()
  | Error _ when find_table db workspace_table <> None -> Ok ()
  | Error _ as e -> e

type workspace_row = {
  ws_id : string;
  ws_provider : string;
  ws_binding : string option;
  ws_created_at : int64;
  ws_last_used_at : int64;
}

let workspace_cells r =
  [ Text r.ws_id; Text r.ws_provider;
    (match r.ws_binding with Some s -> Text s | None -> Null);
    Int r.ws_created_at; Int r.ws_last_used_at ]

let workspace_row_of_cells = function
  | [ Text id; Text provider; binding; Int created; Int last_used ] ->
      Some
        { ws_id = id; ws_provider = provider;
          ws_binding =
            (match binding with Text s -> Some s | _ -> None);
          ws_created_at = created; ws_last_used_at = last_used }
  | _ -> None

(* Phase 89: classified twins for the structure/identity
   domain getters (workspace / project_directory / worktree /
   space / credential / env_secret), same pattern as phase
   88: kind at the raise site, historical forms swallow
   exactly as before, missing rows stay [Ok None] / [Ok []].
   A corrupt credential/env_secret table no longer reads as
   "no such credential". *)
let workspace_all_classified db =
  Result.map
    (List.filter_map workspace_row_of_cells)
    (select_all_classified db workspace_table)

let workspace_all db =
  match workspace_all_classified db with
  | Ok rows -> rows
  | Error _ -> []

let workspace_get_classified db id =
  keyed_first_classified db workspace_table "id" (Text id)
    (fun cells ->
      match workspace_row_of_cells cells with
      | Some r when r.ws_id = id -> Some r
      | _ -> None)
    (fun () ->
      Result.map
        (List.find_opt (fun r -> r.ws_id = id))
        (workspace_all_classified db))

let workspace_get db id =
  match workspace_get_classified db id with
  | Ok v -> v
  | Error _ -> None

(* Insert or replace by id, preserving row position; created_at
   of an existing row is kept (only provider/binding/last_used
   move), matching an ON CONFLICT(id) DO UPDATE of those. *)
let workspace_upsert db row =
  match check_cells (workspace_cells row) with
  | Error _ as e -> e
  | Ok () -> (
      match find_table db workspace_table with
      | None -> Error ("no such table: " ^ workspace_table)
      | Some t -> (
          match workspace_get db row.ws_id with
          | Some old ->
              map_rows_journal db t (fun cells ->
                  match workspace_row_of_cells cells with
                  | Some r when r.ws_id = row.ws_id ->
                      workspace_cells
                        { row with ws_created_at = old.ws_created_at }
                  | _ -> cells)
              |> Result.map (fun () -> ())
          | None -> insert db workspace_table (workspace_cells row)))

let workspace_touch db id now_ms =
  match workspace_get db id with
  | None -> Ok false
  | Some row ->
      Result.map (fun () -> true)
        (workspace_upsert db { row with ws_last_used_at = now_ms })

(* Phase 100: classified twins for the workspace /
   project_directory / worktree / space writes (the write
   side of the phase-89 getter group).  Nine plain writes
   probe through a swallowing getter and blind-insert a
   duplicate PK row on a corrupt segment (workspace upsert,
   project_directory upsert/insert_ignore, worktree create,
   space upsert/insert_ignore/set_value/upsert_batch);
   workspace_touch answers [Ok false] for an existing row;
   the deletes and space_purge_tombstones answer corrupt /
   io refusals as indistinguishable bare strings.  On a
   deleted base the FK-less workspace/space writes still
   blind-insert, while project_directory/worktree are only
   stopped by the FK parent read.  The twins probe through
   the classified getters and refuse on a failed read,
   writing nothing; kind at the raise site, historical
   message verbatim.  Plain forms keep their exact
   historical behaviour, swallowing included; the three
   deletes (no swallow) become the twins' string wrappers. *)
let workspace_upsert_classified db row =
  match check_cells_classified (workspace_cells row) with
  | Error _ as e -> e
  | Ok () -> (
      match find_table db workspace_table with
      | None ->
          Error (classified Other_error ("no such table: " ^ workspace_table))
      | Some t -> (
          match workspace_get_classified db row.ws_id with
          | Error _ as e -> e
          | Ok (Some old) ->
              map_rows_journal_classified db t (fun cells ->
                  match workspace_row_of_cells cells with
                  | Some r when r.ws_id = row.ws_id ->
                      workspace_cells
                        { row with ws_created_at = old.ws_created_at }
                  | _ -> cells)
              |> Result.map (fun () -> ())
          | Ok None -> insert_classified db workspace_table (workspace_cells row)))

let workspace_touch_classified db id now_ms =
  match workspace_get_classified db id with
  | Error _ as e -> e
  | Ok None -> Ok false
  | Ok (Some row) ->
      Result.map (fun () -> true)
        (workspace_upsert_classified db { row with ws_last_used_at = now_ms })

let workspace_delete_classified db id =
  Result.map (fun n -> n > 0)
    (delete_where_classified db workspace_table (fun row ->
         match row with Text k :: _ -> k = id | _ -> false))

let workspace_delete db id =
  Result.map_error classified_error_to_string
    (workspace_delete_classified db id)

(* ---- project_directory / worktree / space semantics (phase 11) ----

   project_directory(5) and worktree(4): PK (project_id,
   directory), FK to project ON DELETE CASCADE in sqlite.  The
   cascade is enforced at the raw row layer since phase 24,
   and sqlite FK parent checks cannot see a duck project row.
   space(4): PK (space, key), no FK; meta rows live in the
   empty space at revision 0 (epoch / floor:<space>). *)

let project_directory_table = "project_directory"

let project_directory_columns =
  [ "project_id"; "directory"; "type"; "strategy"; "time_created" ]

let project_directory_init db =
  match
    create_table db project_directory_table project_directory_columns
  with
  | Ok () -> Ok ()
  | Error _ when find_table db project_directory_table <> None -> Ok ()
  | Error _ as e -> e

type project_directory_row = {
  pd_project_id : string;
  pd_directory : string;
  pd_type : string option;
  pd_strategy : string option;
  pd_created : int64;
}

let project_directory_cells r =
  let text = function Some s -> Text s | None -> Null in
  [ Text r.pd_project_id; Text r.pd_directory; text r.pd_type;
    text r.pd_strategy; Int r.pd_created ]

let project_directory_row_of_cells = function
  | [ Text project_id; Text directory; type_; strategy; Int created ] ->
      let text = function Text s -> Some s | _ -> None in
      Some
        { pd_project_id = project_id; pd_directory = directory;
          pd_type = text type_; pd_strategy = text strategy;
          pd_created = created }
  | _ -> None

let project_directory_all_classified db =
  Result.map
    (List.filter_map project_directory_row_of_cells)
    (select_all_classified db project_directory_table)

let project_directory_all db =
  match project_directory_all_classified db with
  | Ok rows -> rows
  | Error _ -> []

(* time_created DESC, directory ASC (same order as worktree list) *)
let project_directory_list_classified db project_id =
  Result.map
    (fun rows ->
      rows
      |> List.filter (fun r -> r.pd_project_id = project_id)
      |> List.sort (fun a b ->
             match Int64.compare b.pd_created a.pd_created with
             | 0 -> String.compare a.pd_directory b.pd_directory
             | n -> n))
    (keyed_list_classified db project_directory_table "project_id"
       (Text project_id) project_directory_row_of_cells
       (fun () -> project_directory_all_classified db))

let project_directory_list db project_id =
  match project_directory_list_classified db project_id with
  | Ok rows -> rows
  | Error _ -> []

let project_directory_get_classified db project_id directory =
  keyed_first_classified db project_directory_table "project_id"
    (Text project_id)
    (fun cells ->
      match project_directory_row_of_cells cells with
      | Some r
        when r.pd_project_id = project_id
             && r.pd_directory = directory ->
          Some r
      | _ -> None)
    (fun () ->
      Result.map
        (List.find_opt
           (fun r ->
             r.pd_project_id = project_id
             && r.pd_directory = directory))
        (project_directory_all_classified db))

let project_directory_get db project_id directory =
  match project_directory_get_classified db project_id directory with
  | Ok v -> v
  | Error _ -> None

(* Insert, or on PK conflict update type+strategy only
   (time_created keeps the first write). *)
let project_directory_upsert db row =
  match check_cells (project_directory_cells row) with
  | Error _ as e -> e
  | Ok () -> (
      match find_table db project_directory_table with
      | None -> Error ("no such table: " ^ project_directory_table)
      | Some t -> (
          match
            project_directory_get db row.pd_project_id row.pd_directory
          with
          | Some old ->
              map_rows_journal db t (fun cells ->
                  match project_directory_row_of_cells cells with
                  | Some r
                    when r.pd_project_id = row.pd_project_id
                         && r.pd_directory = row.pd_directory ->
                      project_directory_cells
                        { row with pd_created = old.pd_created }
                  | _ -> cells)
              |> Result.map (fun () -> ())
          | None ->
              insert db project_directory_table
                (project_directory_cells row)))

(* INSERT OR IGNORE by PK: existing row is a no-op. *)
let project_directory_insert_ignore db row =
  match check_cells (project_directory_cells row) with
  | Error _ as e -> e
  | Ok () ->
      if
        project_directory_get db row.pd_project_id row.pd_directory
        <> None
      then Ok ()
      else
        insert db project_directory_table
          (project_directory_cells row)

let project_directory_upsert_classified db row =
  match check_cells_classified (project_directory_cells row) with
  | Error _ as e -> e
  | Ok () -> (
      match find_table db project_directory_table with
      | None ->
          Error
            (classified Other_error
               ("no such table: " ^ project_directory_table))
      | Some t -> (
          match
            project_directory_get_classified db row.pd_project_id
              row.pd_directory
          with
          | Error _ as e -> e
          | Ok (Some old) ->
              map_rows_journal_classified db t (fun cells ->
                  match project_directory_row_of_cells cells with
                  | Some r
                    when r.pd_project_id = row.pd_project_id
                         && r.pd_directory = row.pd_directory ->
                      project_directory_cells
                        { row with pd_created = old.pd_created }
                  | _ -> cells)
              |> Result.map (fun () -> ())
          | Ok None ->
              insert_classified db project_directory_table
                (project_directory_cells row)))

let project_directory_insert_ignore_classified db row =
  match check_cells_classified (project_directory_cells row) with
  | Error _ as e -> e
  | Ok () -> (
      match
        project_directory_get_classified db row.pd_project_id
          row.pd_directory
      with
      | Error _ as e -> e
      | Ok (Some _) -> Ok ()
      | Ok None ->
          insert_classified db project_directory_table
            (project_directory_cells row))

let project_directory_delete_classified db project_id directory =
  Result.map (fun n -> n > 0)
    (delete_where_classified db project_directory_table (fun row ->
         match project_directory_row_of_cells row with
         | Some r ->
             r.pd_project_id = project_id
             && r.pd_directory = directory
         | None -> false))

let project_directory_delete db project_id directory =
  Result.map_error classified_error_to_string
    (project_directory_delete_classified db project_id directory)

let worktree_table = "worktree"

let worktree_columns =
  [ "project_id"; "directory"; "strategy"; "time_created" ]

let worktree_init db =
  match create_table db worktree_table worktree_columns with
  | Ok () -> Ok ()
  | Error _ when find_table db worktree_table <> None -> Ok ()
  | Error _ as e -> e

type worktree_row = {
  wt_project_id : string;
  wt_directory : string;
  wt_strategy : string option;
  wt_created : int64;
}

let worktree_cells r =
  [ Text r.wt_project_id; Text r.wt_directory;
    (match r.wt_strategy with Some s -> Text s | None -> Null);
    Int r.wt_created ]

let worktree_row_of_cells = function
  | [ Text project_id; Text directory; strategy; Int created ] ->
      Some
        { wt_project_id = project_id; wt_directory = directory;
          wt_strategy =
            (match strategy with Text s -> Some s | _ -> None);
          wt_created = created }
  | _ -> None

let worktree_all_classified db =
  Result.map
    (List.filter_map worktree_row_of_cells)
    (select_all_classified db worktree_table)

let worktree_all db =
  match worktree_all_classified db with
  | Ok rows -> rows
  | Error _ -> []

(* ops.list order: time_created DESC, directory ASC *)
let worktree_list_classified db project_id =
  Result.map
    (fun rows ->
      rows
      |> List.filter (fun r -> r.wt_project_id = project_id)
      |> List.sort (fun a b ->
             match Int64.compare b.wt_created a.wt_created with
             | 0 -> String.compare a.wt_directory b.wt_directory
             | n -> n))
    (keyed_list_classified db worktree_table "project_id"
       (Text project_id) worktree_row_of_cells
       (fun () -> worktree_all_classified db))

let worktree_list db project_id =
  match worktree_list_classified db project_id with
  | Ok rows -> rows
  | Error _ -> []

let worktree_find_classified db project_id directory =
  keyed_first_classified db worktree_table "project_id"
    (Text project_id)
    (fun cells ->
      match worktree_row_of_cells cells with
      | Some r
        when r.wt_project_id = project_id
             && r.wt_directory = directory ->
          Some r
      | _ -> None)
    (fun () ->
      Result.map
        (List.find_opt
           (fun r ->
             r.wt_project_id = project_id
             && r.wt_directory = directory))
        (worktree_all_classified db))

let worktree_find db project_id directory =
  match worktree_find_classified db project_id directory with
  | Ok v -> v
  | Error _ -> None

(* ops.create: insert; on conflict update strategy only
   (time_created kept).  Without [replace] the update lands
   only when a strategy is supplied and the stored strategy
   IS NULL; a strategy-less rediscovery never updates.
   Returns whether a row was inserted or updated. *)
let worktree_create db ~project_id ~directory ~strategy ~replace
    ~now_ms =
  let row =
    { wt_project_id = project_id; wt_directory = directory;
      wt_strategy = strategy; wt_created = now_ms }
  in
  match check_cells (worktree_cells row) with
  | Error _ as e -> e
  | Ok () -> (
      match find_table db worktree_table with
      | None -> Error ("no such table: " ^ worktree_table)
      | Some t -> (
          match worktree_find db project_id directory with
          | None ->
              Result.map (fun () -> true)
                (insert db worktree_table (worktree_cells row))
          | Some old ->
              let lands =
                replace
                || (strategy <> None && old.wt_strategy = None)
              in
              if not lands then Ok false
              else begin
                map_rows_journal db t (fun cells ->
                    match worktree_row_of_cells cells with
                    | Some r
                      when r.wt_project_id = project_id
                           && r.wt_directory = directory ->
                        worktree_cells { r with wt_strategy = strategy }
                    | _ -> cells)
                |> Result.map (fun () -> true)
              end))

let worktree_create_classified db ~project_id ~directory ~strategy
    ~replace ~now_ms =
  let row =
    { wt_project_id = project_id; wt_directory = directory;
      wt_strategy = strategy; wt_created = now_ms }
  in
  match check_cells_classified (worktree_cells row) with
  | Error _ as e -> e
  | Ok () -> (
      match find_table db worktree_table with
      | None ->
          Error (classified Other_error ("no such table: " ^ worktree_table))
      | Some t -> (
          match worktree_find_classified db project_id directory with
          | Error _ as e -> e
          | Ok None ->
              Result.map (fun () -> true)
                (insert_classified db worktree_table (worktree_cells row))
          | Ok (Some old) ->
              let lands =
                replace
                || (strategy <> None && old.wt_strategy = None)
              in
              if not lands then Ok false
              else begin
                map_rows_journal_classified db t (fun cells ->
                    match worktree_row_of_cells cells with
                    | Some r
                      when r.wt_project_id = project_id
                           && r.wt_directory = directory ->
                        worktree_cells { r with wt_strategy = strategy }
                    | _ -> cells)
                |> Result.map (fun () -> true)
              end))

let worktree_delete_classified db project_id directory =
  Result.map (fun n -> n > 0)
    (delete_where_classified db worktree_table (fun row ->
         match worktree_row_of_cells row with
         | Some r ->
             r.wt_project_id = project_id
             && r.wt_directory = directory
         | None -> false))

let worktree_delete db project_id directory =
  Result.map_error classified_error_to_string
    (worktree_delete_classified db project_id directory)

let space_table = "space"

let space_columns = [ "space"; "key"; "value"; "revision" ]

let space_init db =
  match create_table db space_table space_columns with
  | Ok () -> Ok ()
  | Error _ when find_table db space_table <> None -> Ok ()
  | Error _ as e -> e

type space_row = {
  sp_space : string;
  sp_key : string;
  sp_value : string option;
  sp_revision : int64;
}

let space_cells r =
  [ Text r.sp_space; Text r.sp_key;
    (match r.sp_value with Some s -> Text s | None -> Null);
    Int r.sp_revision ]

let space_row_of_cells = function
  | [ Text space; Text key; value; Int revision ] ->
      Some
        { sp_space = space; sp_key = key;
          sp_value =
            (match value with Text s -> Some s | _ -> None);
          sp_revision = revision }
  | _ -> None

let space_all_classified db =
  Result.map
    (List.filter_map space_row_of_cells)
    (select_all_classified db space_table)

let space_all db =
  match space_all_classified db with
  | Ok rows -> rows
  | Error _ -> []

let space_get_classified db space key =
  keyed_first_classified db space_table "key" (Text key)
    (fun cells ->
      match space_row_of_cells cells with
      | Some r when r.sp_space = space && r.sp_key = key -> Some r
      | _ -> None)
    (fun () ->
      Result.map
        (List.find_opt (fun r -> r.sp_space = space && r.sp_key = key))
        (space_all_classified db))

let space_get db space key =
  match space_get_classified db space key with
  | Ok v -> v
  | Error _ -> None

(* Meta rows (space = ""), insertion order. *)
let space_meta_rows_classified db =
  keyed_list_classified db space_table "space" (Text "")
    space_row_of_cells
    (fun () ->
      Result.map
        (List.filter (fun r -> r.sp_space = ""))
        (space_all_classified db))

let space_meta_rows db =
  match space_meta_rows_classified db with
  | Ok rows -> rows
  | Error _ -> []

(* Data rows (space <> ""), ORDER BY space, revision. *)
let space_data_rows_classified db =
  Result.map
    (fun rows ->
      rows
      |> List.filter (fun r -> r.sp_space <> "")
      |> List.sort (fun a b ->
             match String.compare a.sp_space b.sp_space with
             | 0 -> Int64.compare a.sp_revision b.sp_revision
             | n -> n))
    (space_all_classified db)

let space_data_rows db =
  match space_data_rows_classified db with
  | Ok rows -> rows
  | Error _ -> []

(* ON CONFLICT(space, key) DO UPDATE SET value, revision;
   row position preserved. *)
let space_upsert db row =
  match check_cells (space_cells row) with
  | Error _ as e -> e
  | Ok () -> (
      match find_table db space_table with
      | None -> Error ("no such table: " ^ space_table)
      | Some t -> (
          match space_get db row.sp_space row.sp_key with
          | Some _ ->
              map_rows_journal db t (fun cells ->
                  match space_row_of_cells cells with
                  | Some r
                    when r.sp_space = row.sp_space
                         && r.sp_key = row.sp_key ->
                      space_cells row
                  | _ -> cells)
              |> Result.map (fun () -> ())
          | None -> insert db space_table (space_cells row)))

(* Batch upsert (SpaceRows.write transaction): every row is
   bound-checked before any row moves, so a rejected batch
   writes nothing. *)
let space_upsert_batch db rows =
  let rec check = function
    | [] -> Ok ()
    | row :: rest -> (
        match check_cells (space_cells row) with
        | Error _ as e -> e
        | Ok () -> check rest)
  in
  match check rows with
  | Error _ as e -> e
  | Ok () -> (
      match find_table db space_table with
      | None -> Error ("no such table: " ^ space_table)
      | Some t ->
          (* row bound too: count distinct new PKs up front *)
          let new_keys =
            List.fold_left
              (fun acc row ->
                if
                  space_get db row.sp_space row.sp_key <> None
                  || List.mem (row.sp_space, row.sp_key) acc
                then acc
                else (row.sp_space, row.sp_key) :: acc)
              [] rows
          in
          if t.row_count + List.length new_keys > max_rows then
            Error ("over " ^ string_of_int max_rows ^ " rows")
          else
            List.fold_left
              (fun acc row ->
                match acc with
                | Error _ as e -> e
                | Ok () -> space_upsert db row)
              (Ok ()) rows)

(* ON CONFLICT(space, key) DO NOTHING (epoch claim). *)
let space_insert_ignore db row =
  match check_cells (space_cells row) with
  | Error _ as e -> e
  | Ok () ->
      if space_get db row.sp_space row.sp_key <> None then Ok ()
      else insert db space_table (space_cells row)

(* ON CONFLICT(space, key) DO UPDATE SET value only (epoch /
   floor meta rows: revision stays as first written). *)
let space_set_value db ~space ~key ~value =
  let row =
    { sp_space = space; sp_key = key; sp_value = value;
      sp_revision = 0L }
  in
  match check_cells (space_cells row) with
  | Error _ as e -> e
  | Ok () -> (
      match find_table db space_table with
      | None -> Error ("no such table: " ^ space_table)
      | Some t -> (
          match space_get db space key with
          | Some _ ->
              map_rows_journal db t (fun cells ->
                  match space_row_of_cells cells with
                  | Some r when r.sp_space = space && r.sp_key = key ->
                      space_cells { r with sp_value = value }
                  | _ -> cells)
              |> Result.map (fun () -> ())
          | None -> insert db space_table (space_cells row)))

(* SpaceRows.purge: delete tombstones (value IS NULL) at or
   below [highest] in [space], and upsert the floor meta row
   (value only) in the same call.  Returns rows deleted. *)
let space_purge_tombstones db ~space ~highest =
  match
    delete_where db space_table (fun row ->
        match space_row_of_cells row with
        | Some r ->
            r.sp_space = space && r.sp_value = None
            && r.sp_revision <= highest
        | None -> false)
  with
  | Error _ as e -> e
  | Ok deleted -> (
      match
        space_set_value db ~space:"" ~key:("floor:" ^ space)
          ~value:(Some (Int64.to_string highest))
      with
      | Ok () -> Ok deleted
      | Error _ as e -> e)

(* Phase 100 space twins: the batch twin resolves every
   row's existence through the classified getter before
   any row moves (the plain batch counts existing rows as
   new on a failed read, then blind-inserts each), and
   the purge twin classifies both the tombstone delete
   and the floor write. *)
let space_upsert_classified db row =
  match check_cells_classified (space_cells row) with
  | Error _ as e -> e
  | Ok () -> (
      match find_table db space_table with
      | None ->
          Error (classified Other_error ("no such table: " ^ space_table))
      | Some t -> (
          match space_get_classified db row.sp_space row.sp_key with
          | Error _ as e -> e
          | Ok (Some _) ->
              map_rows_journal_classified db t (fun cells ->
                  match space_row_of_cells cells with
                  | Some r
                    when r.sp_space = row.sp_space
                         && r.sp_key = row.sp_key ->
                      space_cells row
                  | _ -> cells)
              |> Result.map (fun () -> ())
          | Ok None -> insert_classified db space_table (space_cells row)))

let space_upsert_batch_classified db rows =
  let rec check = function
    | [] -> Ok ()
    | row :: rest -> (
        match check_cells_classified (space_cells row) with
        | Error _ as e -> e
        | Ok () -> check rest)
  in
  match check rows with
  | Error _ as e -> e
  | Ok () -> (
      match find_table db space_table with
      | None ->
          Error (classified Other_error ("no such table: " ^ space_table))
      | Some t -> (
          let rec count_new acc = function
            | [] -> Ok acc
            | row :: rest -> (
                match space_get_classified db row.sp_space row.sp_key with
                | Error _ as e -> e
                | Ok (Some _) -> count_new acc rest
                | Ok None ->
                    if List.mem (row.sp_space, row.sp_key) acc then
                      count_new acc rest
                    else
                      count_new ((row.sp_space, row.sp_key) :: acc) rest)
          in
          match count_new [] rows with
          | Error _ as e -> e
          | Ok new_keys ->
              if t.row_count + List.length new_keys > max_rows then
                Error
                  (classified Other_error
                     ("over " ^ string_of_int max_rows ^ " rows"))
              else
                List.fold_left
                  (fun acc row ->
                    match acc with
                    | Error _ as e -> e
                    | Ok () -> space_upsert_classified db row)
                  (Ok ()) rows))

let space_insert_ignore_classified db row =
  match check_cells_classified (space_cells row) with
  | Error _ as e -> e
  | Ok () -> (
      match space_get_classified db row.sp_space row.sp_key with
      | Error _ as e -> e
      | Ok (Some _) -> Ok ()
      | Ok None -> insert_classified db space_table (space_cells row))

let space_set_value_classified db ~space ~key ~value =
  let row =
    { sp_space = space; sp_key = key; sp_value = value;
      sp_revision = 0L }
  in
  match check_cells_classified (space_cells row) with
  | Error _ as e -> e
  | Ok () -> (
      match find_table db space_table with
      | None ->
          Error (classified Other_error ("no such table: " ^ space_table))
      | Some t -> (
          match space_get_classified db space key with
          | Error _ as e -> e
          | Ok (Some _) ->
              map_rows_journal_classified db t (fun cells ->
                  match space_row_of_cells cells with
                  | Some r when r.sp_space = space && r.sp_key = key ->
                      space_cells { r with sp_value = value }
                  | _ -> cells)
              |> Result.map (fun () -> ())
          | Ok None -> insert_classified db space_table (space_cells row)))

let space_purge_tombstones_classified db ~space ~highest =
  match
    delete_where_classified db space_table (fun row ->
        match space_row_of_cells row with
        | Some r ->
            r.sp_space = space && r.sp_value = None
            && r.sp_revision <= highest
        | None -> false)
  with
  | Error _ as e -> e
  | Ok deleted -> (
      match
        space_set_value_classified db ~space:"" ~key:("floor:" ^ space)
          ~value:(Some (Int64.to_string highest))
      with
      | Ok () -> Ok deleted
      | Error _ as e -> e)

(* ---- instruction_entry (phase 12) ---- *)

let instruction_entry_table = "instruction_entry"

let instruction_entry_columns =
  [ "session_id"; "key"; "value"; "removed"; "time_created";
    "time_updated" ]

let instruction_entry_init db =
  match
    create_table db instruction_entry_table instruction_entry_columns
  with
  | Ok () -> Ok ()
  | Error _ when find_table db instruction_entry_table <> None -> Ok ()
  | Error _ as e -> e

type instruction_entry_row = {
  ie_session_id : string;
  ie_key : string;
  ie_value : string option;
  ie_removed : bool;
  ie_created : int64;
  ie_updated : int64;
}

let instruction_entry_cells r =
  [ Text r.ie_session_id; Text r.ie_key;
    (match r.ie_value with Some s -> Text s | None -> Null);
    Int (if r.ie_removed then 1L else 0L); Int r.ie_created;
    Int r.ie_updated ]

let instruction_entry_row_of_cells = function
  | [ Text session_id; Text key; value; Int removed; Int created;
      Int updated ] ->
      Some
        { ie_session_id = session_id; ie_key = key;
          ie_value =
            (match value with Text s -> Some s | _ -> None);
          ie_removed = removed <> 0L; ie_created = created;
          ie_updated = updated }
  | _ -> None

(* Phase 90: classified twins for the instruction / inbox /
   job / event domain getters, same pattern as phase 88/89:
   kind at the raise site, historical forms swallow exactly
   as before, missing rows stay [Ok None] / [Ok []].  A
   corrupt instruction table no longer reads as "no
   instructions", a corrupt inbox as "no queued messages",
   a corrupt job table as "no such job" (re-run risk), a
   corrupt event log as "no events" (replay divergence). *)
let instruction_entry_all_classified db =
  Result.map
    (List.filter_map instruction_entry_row_of_cells)
    (select_all_classified db instruction_entry_table)

let instruction_entry_all db =
  match instruction_entry_all_classified db with
  | Ok rows -> rows
  | Error _ -> []

let instruction_entry_list_classified db session_id =
  keyed_list_classified db instruction_entry_table "session_id"
    (Text session_id) instruction_entry_row_of_cells
    (fun () ->
      Result.map
        (List.filter (fun r -> r.ie_session_id = session_id))
        (instruction_entry_all_classified db))

let instruction_entry_list db session_id =
  match instruction_entry_list_classified db session_id with
  | Ok rows -> rows
  | Error _ -> []

let instruction_entry_get_classified db session_id key =
  keyed_first_classified db instruction_entry_table "session_id"
    (Text session_id)
    (fun cells ->
      match instruction_entry_row_of_cells cells with
      | Some r when r.ie_session_id = session_id && r.ie_key = key ->
          Some r
      | _ -> None)
    (fun () ->
      Result.map
        (List.find_opt
           (fun r -> r.ie_session_id = session_id && r.ie_key = key))
        (instruction_entry_all_classified db))

let instruction_entry_get db session_id key =
  match instruction_entry_get_classified db session_id key with
  | Ok v -> v
  | Error _ -> None

(* ON CONFLICT(session_id, key) DO UPDATE SET value, removed,
   time_updated (time_created keeps the first write). *)
let instruction_entry_upsert db row =
  match check_cells (instruction_entry_cells row) with
  | Error _ as e -> e
  | Ok () -> (
      match find_table db instruction_entry_table with
      | None -> Error ("no such table: " ^ instruction_entry_table)
      | Some t -> (
          match
            instruction_entry_get db row.ie_session_id row.ie_key
          with
          | Some old ->
              map_rows_journal db t (fun cells ->
                  match instruction_entry_row_of_cells cells with
                  | Some r
                    when r.ie_session_id = row.ie_session_id
                         && r.ie_key = row.ie_key ->
                      instruction_entry_cells
                        { row with ie_created = old.ie_created }
                  | _ -> cells)
              |> Result.map (fun () -> ())
          | None ->
              insert db instruction_entry_table
                (instruction_entry_cells row)))

let instruction_entry_insert_ignore db row =
  match check_cells (instruction_entry_cells row) with
  | Error _ as e -> e
  | Ok () ->
      if instruction_entry_get db row.ie_session_id row.ie_key <> None
      then Ok ()
      else
        insert db instruction_entry_table
          (instruction_entry_cells row)

(* Phase 96: classified twins for the instruction domain
   writes (instruction_entry / instruction_state /
   instruction_blob).  Six of the plain writes swallow
   their internal getter: on a corrupt entry table
   [instruction_entry_copy_session] copies 0 rows and
   reports [Ok] (fork seed silently empty), upsert /
   insert_ignore insert a duplicate (session_id, key)
   row (200 -> 201, time_created reset), state
   save_current / insert_ignore duplicate the session
   row (epoch/initial reset shape), and blob_put
   duplicates the hash row.  The twins refuse on the
   classified internal reads (kind at the raise site,
   historical message verbatim) and write nothing.  The
   plain forms keep their exact historical behaviour,
   swallowing included -- the twins are the safe shape. *)
let instruction_entry_upsert_classified db row =
  match check_cells_classified (instruction_entry_cells row) with
  | Error _ as e -> e
  | Ok () -> (
      match find_table db instruction_entry_table with
      | None ->
          Error
            (classified Other_error
               ("no such table: " ^ instruction_entry_table))
      | Some t -> (
          match
            instruction_entry_get_classified db row.ie_session_id
              row.ie_key
          with
          | Error _ as e -> e
          | Ok (Some old) ->
              map_rows_journal_classified db t (fun cells ->
                  match instruction_entry_row_of_cells cells with
                  | Some r
                    when r.ie_session_id = row.ie_session_id
                         && r.ie_key = row.ie_key ->
                      instruction_entry_cells
                        { row with ie_created = old.ie_created }
                  | _ -> cells)
          | Ok None ->
              insert_classified db instruction_entry_table
                (instruction_entry_cells row)))

let instruction_entry_insert_ignore_classified db row =
  match check_cells_classified (instruction_entry_cells row) with
  | Error _ as e -> e
  | Ok () -> (
      match
        instruction_entry_get_classified db row.ie_session_id
          row.ie_key
      with
      | Error _ as e -> e
      | Ok (Some _) -> Ok ()
      | Ok None ->
          insert_classified db instruction_entry_table
            (instruction_entry_cells row))

(* Fork seeding: INSERT OR IGNORE ... SELECT parent rows, with
   fresh created/updated stamps.  Every row is bound-checked
   before any row moves. *)
let instruction_entry_copy_session db ~parent_id ~child_id ~now_ms =
  let rows =
    List.map
      (fun r ->
        { r with ie_session_id = child_id; ie_created = now_ms;
          ie_updated = now_ms })
      (instruction_entry_list db parent_id)
  in
  let rec check = function
    | [] -> Ok ()
    | row :: rest -> (
        match check_cells (instruction_entry_cells row) with
        | Error _ as e -> e
        | Ok () -> check rest)
  in
  match check rows with
  | Error _ as e -> e
  | Ok () ->
      List.fold_left
        (fun acc row ->
          match acc with
          | Error _ as e -> e
          | Ok () -> instruction_entry_insert_ignore db row)
        (Ok ()) rows

let instruction_entry_copy_session_classified db ~parent_id
    ~child_id ~now_ms =
  match instruction_entry_list_classified db parent_id with
  | Error _ as e -> e
  | Ok parent_rows ->
      let rows =
        List.map
          (fun r ->
            { r with ie_session_id = child_id; ie_created = now_ms;
              ie_updated = now_ms })
          parent_rows
      in
      let rec check = function
        | [] -> Ok ()
        | row :: rest -> (
            match
              check_cells_classified (instruction_entry_cells row)
            with
            | Error _ as e -> e
            | Ok () -> check rest)
      in
      (match check rows with
       | Error _ as e -> e
       | Ok () ->
           List.fold_left
             (fun acc row ->
               match acc with
               | Error _ as e -> e
               | Ok () ->
                   instruction_entry_insert_ignore_classified db row)
             (Ok ()) rows)

let instruction_entry_delete_session_classified db session_id =
  delete_where_classified db instruction_entry_table (fun row ->
      match instruction_entry_row_of_cells row with
      | Some r -> r.ie_session_id = session_id
      | None -> false)

let instruction_entry_delete_session db session_id =
  Result.map_error classified_error_to_string
    (instruction_entry_delete_session_classified db session_id)

(* ---- instruction_state (phase 12) ---- *)

let instruction_state_table = "instruction_state"

let instruction_state_columns =
  [ "session_id"; "epoch_start"; "through_seq"; "initial_values";
    "current_values" ]

let instruction_state_init db =
  match
    create_table db instruction_state_table instruction_state_columns
  with
  | Ok () -> Ok ()
  | Error _ when find_table db instruction_state_table <> None -> Ok ()
  | Error _ as e -> e

type instruction_state_row = {
  is_session_id : string;
  is_epoch_start : int;
  is_through_seq : int;
  is_initial : string;
  is_current : string;
}

let instruction_state_cells r =
  [ Text r.is_session_id; Int (Int64.of_int r.is_epoch_start);
    Int (Int64.of_int r.is_through_seq); Text r.is_initial;
    Text r.is_current ]

let instruction_state_row_of_cells = function
  | [ Text session_id; Int epoch; Int through; Text initial;
      Text current ] ->
      Some
        { is_session_id = session_id;
          is_epoch_start = Int64.to_int epoch;
          is_through_seq = Int64.to_int through;
          is_initial = initial; is_current = current }
  | _ -> None

let instruction_state_all_classified db =
  Result.map
    (List.filter_map instruction_state_row_of_cells)
    (select_all_classified db instruction_state_table)

let instruction_state_all db =
  match instruction_state_all_classified db with
  | Ok rows -> rows
  | Error _ -> []

let instruction_state_get_classified db session_id =
  keyed_first_classified db instruction_state_table "session_id"
    (Text session_id)
    (fun cells ->
      match instruction_state_row_of_cells cells with
      | Some r when r.is_session_id = session_id -> Some r
      | _ -> None)
    (fun () ->
      Result.map
        (List.find_opt (fun r -> r.is_session_id = session_id))
        (instruction_state_all_classified db))

let instruction_state_get db session_id =
  match instruction_state_get_classified db session_id with
  | Ok v -> v
  | Error _ -> None

(* instruction_values_save upsert: first insert seeds epoch 0 and
   initial = current; conflict updates current_values only. *)
let instruction_state_save_current db session_id current =
  let row =
    { is_session_id = session_id; is_epoch_start = 0;
      is_through_seq = 0; is_initial = current; is_current = current }
  in
  match check_cells (instruction_state_cells row) with
  | Error _ as e -> e
  | Ok () -> (
      match find_table db instruction_state_table with
      | None -> Error ("no such table: " ^ instruction_state_table)
      | Some t -> (
          match instruction_state_get db session_id with
          | Some _ ->
              map_rows_journal db t (fun cells ->
                  match instruction_state_row_of_cells cells with
                  | Some r when r.is_session_id = session_id ->
                      instruction_state_cells
                        { r with is_current = current }
                  | _ -> cells)
              |> Result.map (fun () -> ())
          | None ->
              insert db instruction_state_table
                (instruction_state_cells row)))

(* advanceEpoch: epoch/through move, initial := current; no row
   is a no-op. *)
let instruction_state_save_current_classified db session_id current =
  let row =
    { is_session_id = session_id; is_epoch_start = 0;
      is_through_seq = 0; is_initial = current; is_current = current }
  in
  match check_cells_classified (instruction_state_cells row) with
  | Error _ as e -> e
  | Ok () -> (
      match find_table db instruction_state_table with
      | None ->
          Error
            (classified Other_error
               ("no such table: " ^ instruction_state_table))
      | Some t -> (
          match instruction_state_get_classified db session_id with
          | Error _ as e -> e
          | Ok (Some _) ->
              map_rows_journal_classified db t (fun cells ->
                  match instruction_state_row_of_cells cells with
                  | Some r when r.is_session_id = session_id ->
                      instruction_state_cells
                        { r with is_current = current }
                  | _ -> cells)
          | Ok None ->
              insert_classified db instruction_state_table
                (instruction_state_cells row)))

let instruction_state_advance_classified db session_id epoch_start =
  match find_table db instruction_state_table with
  | None ->
      Error
        (classified Other_error
           ("no such table: " ^ instruction_state_table))
  | Some t ->
      map_rows_journal_classified db t (fun cells ->
          match instruction_state_row_of_cells cells with
          | Some r when r.is_session_id = session_id ->
              instruction_state_cells
                { r with is_epoch_start = epoch_start;
                  is_through_seq = epoch_start;
                  is_initial = r.is_current }
          | _ -> cells)

let instruction_state_advance db session_id epoch_start =
  Result.map_error classified_error_to_string
    (instruction_state_advance_classified db session_id epoch_start)

let instruction_state_insert_ignore db row =
  match check_cells (instruction_state_cells row) with
  | Error _ as e -> e
  | Ok () ->
      if instruction_state_get db row.is_session_id <> None then Ok ()
      else
        insert db instruction_state_table
          (instruction_state_cells row)

let instruction_state_insert_ignore_classified db row =
  match check_cells_classified (instruction_state_cells row) with
  | Error _ as e -> e
  | Ok () -> (
      match instruction_state_get_classified db row.is_session_id with
      | Error _ as e -> e
      | Ok (Some _) -> Ok ()
      | Ok None ->
          insert_classified db instruction_state_table
            (instruction_state_cells row))

let instruction_state_delete_session_classified db session_id =
  delete_where_classified db instruction_state_table (fun row ->
      match instruction_state_row_of_cells row with
      | Some r -> r.is_session_id = session_id
      | None -> false)

let instruction_state_delete_session db session_id =
  Result.map_error classified_error_to_string
    (instruction_state_delete_session_classified db session_id)

(* ---- session_inbox (phase 12) ---- *)

let session_inbox_table = "session_inbox"

let session_inbox_columns =
  [ "id"; "session_id"; "type"; "payload"; "delivery";
    "wake_on_restart"; "enqueued_seq"; "time_created" ]

let session_inbox_init db =
  match create_table db session_inbox_table session_inbox_columns with
  | Ok () -> Ok ()
  | Error _ when find_table db session_inbox_table <> None -> Ok ()
  | Error _ as e -> e

type session_inbox_row = {
  si_id : string;
  si_session_id : string;
  si_type : string;
  si_payload : string;
  si_delivery : string;
  si_wake : bool;
  si_enqueued_seq : int;
  si_created : int64;
}

let session_inbox_cells r =
  [ Text r.si_id; Text r.si_session_id; Text r.si_type;
    Text r.si_payload; Text r.si_delivery;
    Int (if r.si_wake then 1L else 0L);
    Int (Int64.of_int r.si_enqueued_seq); Int r.si_created ]

let session_inbox_row_of_cells = function
  | [ Text id; Text session_id; Text type_; Text payload;
      Text delivery; Int wake; Int seq; Int created ] ->
      Some
        { si_id = id; si_session_id = session_id; si_type = type_;
          si_payload = payload; si_delivery = delivery;
          si_wake = wake <> 0L; si_enqueued_seq = Int64.to_int seq;
          si_created = created }
  | _ -> None

let session_inbox_all_classified db =
  Result.map
    (List.filter_map session_inbox_row_of_cells)
    (select_all_classified db session_inbox_table)

let session_inbox_all db =
  match session_inbox_all_classified db with
  | Ok rows -> rows
  | Error _ -> []

(* attach_db load order: ORDER BY enqueued_seq ASC (insertion
   order breaks ties, as the stable sort keeps it). *)
let session_inbox_list_classified db =
  Result.map
    (List.stable_sort
       (fun a b -> compare a.si_enqueued_seq b.si_enqueued_seq))
    (session_inbox_all_classified db)

let session_inbox_list db =
  match session_inbox_list_classified db with
  | Ok rows -> rows
  | Error _ -> []

let session_inbox_get_classified db id =
  keyed_first_classified db session_inbox_table "id" (Text id)
    (fun cells ->
      match session_inbox_row_of_cells cells with
      | Some r when r.si_id = id -> Some r
      | _ -> None)
    (fun () ->
      Result.map
        (List.find_opt (fun r -> r.si_id = id))
        (session_inbox_all_classified db))

let session_inbox_get db id =
  match session_inbox_get_classified db id with
  | Ok v -> v
  | Error _ -> None

(* INSERT OR IGNORE: the PK and the unique
   (session_id, enqueued_seq) index both ignore on conflict. *)
let session_inbox_insert_ignore db row =
  match check_cells (session_inbox_cells row) with
  | Error _ as e -> e
  | Ok () ->
      if
        List.exists
          (fun r ->
            r.si_id = row.si_id
            || (r.si_session_id = row.si_session_id
               && r.si_enqueued_seq = row.si_enqueued_seq))
          (session_inbox_all db)
      then Ok ()
      else insert db session_inbox_table (session_inbox_cells row)

(* Phase 102: classified twins for the session_inbox /
   job writes.  Four plain writes swallow the internal
   read failure and act on it: session_inbox_insert_ignore
   probes through the swallowing [session_inbox_all], so a
   corrupt segment reads as an empty inbox and an existing
   id / (session_id, enqueued_seq) pair is blind-inserted
   as a duplicate; job_insert / job_upsert probe through
   the swallowing [job_get] and blind-insert a duplicate
   notification_id (corrupt segment or deleted base alike,
   job has no FK to stop it), and job_update reports the
   failed read as [Ok false], indistinguishable from a
   genuinely absent job.  The other six answer corrupt /
   io / no-table refusals as indistinguishable bare
   strings.  The twins probe through the classified
   getters and refuse on a failed read, writing nothing;
   kind at the raise site, historical message verbatim.
   Plain forms keep their exact historical behaviour,
   swallowing included; the non-swallowing ones become
   the twins' string wrappers. *)

let session_inbox_insert_ignore_classified db row =
  match check_cells_classified (session_inbox_cells row) with
  | Error _ as e -> e
  | Ok () -> (
      match session_inbox_all_classified db with
      | Error _ as e -> e
      | Ok rows ->
          if
            List.exists
              (fun r ->
                r.si_id = row.si_id
                || (r.si_session_id = row.si_session_id
                   && r.si_enqueued_seq = row.si_enqueued_seq))
              rows
          then Ok ()
          else
            insert_classified db session_inbox_table
              (session_inbox_cells row))

let session_inbox_delete_classified db id =
  Result.map (fun n -> n > 0)
    (delete_where_classified db session_inbox_table (fun row ->
         match session_inbox_row_of_cells row with
         | Some r -> r.si_id = id
         | None -> false))

let session_inbox_delete db id =
  Result.map_error classified_error_to_string
    (session_inbox_delete_classified db id)

let session_inbox_set_delivery_classified db id delivery =
  match find_table db session_inbox_table with
  | None ->
      Error
        (classified Other_error
           ("no such table: " ^ session_inbox_table))
  | Some t ->
      map_rows_journal_classified db t (fun cells ->
          match session_inbox_row_of_cells cells with
          | Some r when r.si_id = id ->
              session_inbox_cells { r with si_delivery = delivery }
          | _ -> cells)

let session_inbox_set_delivery db id delivery =
  Result.map_error classified_error_to_string
    (session_inbox_set_delivery_classified db id delivery)

(* synthetic wake mark: only the session's own synthetic row. *)
let session_inbox_set_wake_classified db ~session_id ~id =
  match find_table db session_inbox_table with
  | None ->
      Error
        (classified Other_error
           ("no such table: " ^ session_inbox_table))
  | Some t ->
      map_rows_journal_classified db t (fun cells ->
          match session_inbox_row_of_cells cells with
          | Some r
            when r.si_id = id && r.si_session_id = session_id
                 && r.si_type = "synthetic" ->
              session_inbox_cells { r with si_wake = true }
          | _ -> cells)

let session_inbox_set_wake db ~session_id ~id =
  Result.map_error classified_error_to_string
    (session_inbox_set_wake_classified db ~session_id ~id)

let session_inbox_delete_session_classified db session_id =
  delete_where_classified db session_inbox_table (fun row ->
      match session_inbox_row_of_cells row with
      | Some r -> r.si_session_id = session_id
      | None -> false)

let session_inbox_delete_session db session_id =
  Result.map_error classified_error_to_string
    (session_inbox_delete_session_classified db session_id)

(* ---- instruction_blob (phase 13) ---- *)

let instruction_blob_table = "instruction_blob"

let instruction_blob_columns = [ "hash"; "value" ]

let instruction_blob_init db =
  match
    create_table db instruction_blob_table instruction_blob_columns
  with
  | Ok () -> Ok ()
  | Error _ when find_table db instruction_blob_table <> None -> Ok ()
  | Error _ as e -> e

type instruction_blob_row = {
  ib_hash : string;
  ib_value : string option;
}

let instruction_blob_cells r =
  [ Text r.ib_hash;
    (match r.ib_value with Some s -> Text s | None -> Null) ]

let instruction_blob_row_of_cells = function
  | [ Text hash; value ] ->
      Some
        { ib_hash = hash;
          ib_value =
            (match value with Text s -> Some s | _ -> None) }
  | _ -> None

let instruction_blob_all_classified db =
  Result.map
    (List.filter_map instruction_blob_row_of_cells)
    (select_all_classified db instruction_blob_table)

let instruction_blob_all db =
  match instruction_blob_all_classified db with
  | Ok rows -> rows
  | Error _ -> []

let instruction_blob_get_classified db hash =
  keyed_first_classified db instruction_blob_table "hash" (Text hash)
    (fun cells ->
      match instruction_blob_row_of_cells cells with
      | Some r when r.ib_hash = hash -> Some r
      | _ -> None)
    (fun () ->
      Result.map
        (List.find_opt (fun r -> r.ib_hash = hash))
        (instruction_blob_all_classified db))

let instruction_blob_get db hash =
  match instruction_blob_get_classified db hash with
  | Ok v -> v
  | Error _ -> None

(* INSERT OR REPLACE INTO instruction_blob (hash, value): the
   whole row is replaced (value may become NULL).  Row position
   is kept, unlike sqlite REPLACE's delete+insert; unobservable,
   reads are by hash only.  No FK, no session scope: blobs are
   content-addressed and shared, remove_session never deletes
   them (same as sqlite). *)
let instruction_blob_put db row =
  match check_cells (instruction_blob_cells row) with
  | Error _ as e -> e
  | Ok () -> (
      match find_table db instruction_blob_table with
      | None -> Error ("no such table: " ^ instruction_blob_table)
      | Some t -> (
          match instruction_blob_get db row.ib_hash with
          | Some _ ->
              map_rows_journal db t (fun cells ->
                  match instruction_blob_row_of_cells cells with
                  | Some r when r.ib_hash = row.ib_hash ->
                      instruction_blob_cells row
                  | _ -> cells)
              |> Result.map (fun () -> ())
          | None ->
              insert db instruction_blob_table
                (instruction_blob_cells row)))

let instruction_blob_put_classified db row =
  match check_cells_classified (instruction_blob_cells row) with
  | Error _ as e -> e
  | Ok () -> (
      match find_table db instruction_blob_table with
      | None ->
          Error
            (classified Other_error
               ("no such table: " ^ instruction_blob_table))
      | Some t -> (
          match instruction_blob_get_classified db row.ib_hash with
          | Error _ as e -> e
          | Ok (Some _) ->
              map_rows_journal_classified db t (fun cells ->
                  match instruction_blob_row_of_cells cells with
                  | Some r when r.ib_hash = row.ib_hash ->
                      instruction_blob_cells row
                  | _ -> cells)
          | Ok None ->
              insert_classified db instruction_blob_table
                (instruction_blob_cells row)))

(* ---- job (phase 13) ----

   notification_id PK; id/session_id/kind/status/recovery NOT
   NULL; child_session_id/title/output/error nullable;
   time_created/time_updated integer NOT NULL.  The schema has
   no FK on session_id (or anywhere), so nothing cascades;
   remove_session deletes duck job rows explicitly anyway so a
   removed session leaves no job rows behind. *)

let job_table = "job"

let job_columns =
  [ "notification_id"; "id"; "session_id"; "child_session_id";
    "kind"; "title"; "status"; "output"; "error"; "recovery";
    "time_created"; "time_updated" ]

let job_init db =
  match create_table db job_table job_columns with
  | Ok () -> Ok ()
  | Error _ when find_table db job_table <> None -> Ok ()
  | Error _ as e -> e

type job_row = {
  jb_notification_id : string;
  jb_id : string;
  jb_session_id : string;
  jb_child_session_id : string option;
  jb_kind : string;
  jb_title : string option;
  jb_status : string;
  jb_output : string option;
  jb_error : string option;
  jb_recovery : string;
  jb_created : int64;
  jb_updated : int64;
}

let job_cells r =
  let opt = function Some s -> Text s | None -> Null in
  [ Text r.jb_notification_id; Text r.jb_id; Text r.jb_session_id;
    opt r.jb_child_session_id; Text r.jb_kind; opt r.jb_title;
    Text r.jb_status; opt r.jb_output; opt r.jb_error;
    Text r.jb_recovery; Int r.jb_created; Int r.jb_updated ]

let job_row_of_cells = function
  | [ Text notification_id; Text id; Text session_id; child;
      Text kind; title; Text status; output; error; Text recovery;
      Int created; Int updated ] ->
      let opt = function Text s -> Some s | _ -> None in
      Some
        { jb_notification_id = notification_id; jb_id = id;
          jb_session_id = session_id;
          jb_child_session_id = opt child; jb_kind = kind;
          jb_title = opt title; jb_status = status;
          jb_output = opt output; jb_error = opt error;
          jb_recovery = recovery; jb_created = created;
          jb_updated = updated }
  | _ -> None

let job_all_classified db =
  Result.map (List.filter_map job_row_of_cells)
    (select_all_classified db job_table)

let job_all db =
  match job_all_classified db with
  | Ok rows -> rows
  | Error _ -> []

let job_get_classified db notification_id =
  keyed_first_classified db job_table "notification_id"
    (Text notification_id)
    (fun cells ->
      match job_row_of_cells cells with
      | Some r when r.jb_notification_id = notification_id -> Some r
      | _ -> None)
    (fun () ->
      Result.map
        (List.find_opt
           (fun r -> r.jb_notification_id = notification_id))
        (job_all_classified db))

let job_get db notification_id =
  match job_get_classified db notification_id with
  | Ok v -> v
  | Error _ -> None

(* No existing caller defines a list order (background jobs are
   in-memory only); the wiring point defines time_created ASC,
   notification_id ASC, same ORDER BY on the sqlite path. *)
let job_list_session_classified db session_id =
  Result.map
    (fun rows ->
      rows
      |> List.filter (fun r -> r.jb_session_id = session_id)
      |> List.sort (fun a b ->
             match Int64.compare a.jb_created b.jb_created with
             | 0 ->
                 String.compare a.jb_notification_id
                   b.jb_notification_id
             | n -> n))
    (keyed_list_classified db job_table "session_id" (Text session_id)
       job_row_of_cells
       (fun () -> job_all_classified db))

let job_list_session db session_id =
  match job_list_session_classified db session_id with
  | Ok rows -> rows
  | Error _ -> []

(* Plain INSERT: a duplicate notification_id is an honest
   error, like sqlite's UNIQUE constraint failure. *)
let job_insert db row =
  match check_cells (job_cells row) with
  | Error _ as e -> e
  | Ok () ->
      if job_get db row.jb_notification_id <> None then
        Error
          ("UNIQUE constraint failed: job.notification_id: "
          ^ row.jb_notification_id)
      else insert db job_table (job_cells row)

(* ON CONFLICT(notification_id) DO UPDATE of every column
   except the PK and time_created (first write wins). *)
let job_upsert db row =
  match check_cells (job_cells row) with
  | Error _ as e -> e
  | Ok () -> (
      match find_table db job_table with
      | None -> Error ("no such table: " ^ job_table)
      | Some t -> (
          match job_get db row.jb_notification_id with
          | Some old ->
              map_rows_journal db t (fun cells ->
                  match job_row_of_cells cells with
                  | Some r
                    when r.jb_notification_id
                         = row.jb_notification_id ->
                      job_cells { row with jb_created = old.jb_created }
                  | _ -> cells)
              |> Result.map (fun () -> ())
          | None -> insert db job_table (job_cells row)))

(* UPDATE job SET status/output/error/time_updated WHERE
   notification_id: output/error are full new values (None
   clears).  Returns whether a row matched. *)
let job_update db notification_id ~status ~output ~error ~now_ms =
  let probe =
    [ Text status;
      (match output with Some s -> Text s | None -> Null);
      (match error with Some s -> Text s | None -> Null) ]
  in
  match check_cells probe with
  | Error _ as e -> e
  | Ok () -> (
      match find_table db job_table with
      | None -> Error ("no such table: " ^ job_table)
      | Some t ->
          let matched = job_get db notification_id <> None in
          if not matched then Ok false
          else
            map_rows_journal db t (fun cells ->
                match job_row_of_cells cells with
                | Some r
                  when r.jb_notification_id = notification_id ->
                    job_cells
                      { r with jb_status = status;
                        jb_output = output; jb_error = error;
                        jb_updated = now_ms }
                | _ -> cells)
            |> Result.map (fun () -> matched))

(* Phase 102 twins (see the session_inbox note above). *)
let job_insert_classified db row =
  match check_cells_classified (job_cells row) with
  | Error _ as e -> e
  | Ok () -> (
      match job_get_classified db row.jb_notification_id with
      | Error _ as e -> e
      | Ok (Some _) ->
          Error
            (classified Other_error
               ("UNIQUE constraint failed: job.notification_id: "
               ^ row.jb_notification_id))
      | Ok None -> insert_classified db job_table (job_cells row))

let job_upsert_classified db row =
  match check_cells_classified (job_cells row) with
  | Error _ as e -> e
  | Ok () -> (
      match find_table db job_table with
      | None ->
          Error (classified Other_error ("no such table: " ^ job_table))
      | Some t -> (
          match job_get_classified db row.jb_notification_id with
          | Error _ as e -> e
          | Ok (Some old) ->
              map_rows_journal_classified db t (fun cells ->
                  match job_row_of_cells cells with
                  | Some r
                    when r.jb_notification_id
                         = row.jb_notification_id ->
                      job_cells { row with jb_created = old.jb_created }
                  | _ -> cells)
          | Ok None -> insert_classified db job_table (job_cells row)))

let job_update_classified db notification_id ~status ~output ~error
    ~now_ms =
  let probe =
    [ Text status;
      (match output with Some s -> Text s | None -> Null);
      (match error with Some s -> Text s | None -> Null) ]
  in
  match check_cells_classified probe with
  | Error _ as e -> e
  | Ok () -> (
      match find_table db job_table with
      | None ->
          Error (classified Other_error ("no such table: " ^ job_table))
      | Some t -> (
          match job_get_classified db notification_id with
          | Error _ as e -> e
          | Ok None -> Ok false
          | Ok (Some _) ->
              map_rows_journal_classified db t (fun cells ->
                  match job_row_of_cells cells with
                  | Some r
                    when r.jb_notification_id = notification_id ->
                      job_cells
                        { r with jb_status = status;
                          jb_output = output; jb_error = error;
                          jb_updated = now_ms }
                  | _ -> cells)
              |> Result.map (fun () -> true)))

let job_delete_classified db notification_id =
  Result.map (fun n -> n > 0)
    (delete_where_classified db job_table (fun row ->
         match job_row_of_cells row with
         | Some r -> r.jb_notification_id = notification_id
         | None -> false))

let job_delete db notification_id =
  Result.map_error classified_error_to_string
    (job_delete_classified db notification_id)

let job_delete_session_classified db session_id =
  delete_where_classified db job_table (fun row ->
      match job_row_of_cells row with
      | Some r -> r.jb_session_id = session_id
      | None -> false)

let job_delete_session db session_id =
  Result.map_error classified_error_to_string
    (job_delete_session_classified db session_id)

(* ---- account / control_account / event / session_asset
   (phase 14) ----

   account (8 cols, id PK) and control_account (8 cols,
   (email,url) PK) carry access/refresh tokens: wiring them
   follows the phase-14 assignment, but the credential /
   env_secret caveat applies in full -- on the duck path the
   tokens live in the duck file (0600, atomic save) and the
   original binary cannot read them (same-library inter-read
   unmet).  No OCaml SQL caller reads/writes either table yet
   (grep-verified; account_state.active_account_id FKs to
   account but nothing writes account rows), so the store
   modules are the wiring points, like job in phase 13.
   account_state's ON DELETE SET NULL is enforced at the raw
   row layer since phase 24.
   event (6 cols, id PK, FK aggregate_id ->
   event_sequence ON DELETE CASCADE): no SQL caller either
   (durable events go through event_sequence append); the
   cascade is enforced at the raw row layer since phase 24;
   delete_aggregate remains as an explicit entry point.  Unique (aggregate_id, seq) is
   not in the schema, so insert only checks the PK.
   session_asset (21 cols, id PK, FK session_id ->
   session_v2 CASCADE, blob_id -> blob_v2 SET NULL): real
   readers exist (list/all in sqlite_store, now dispatching);
   the asset_rows_sql write scripts still run against sqlite
   (blob subqueries), so duck rows come from the store
   wiring point and sqlite-written rows are invisible on the
   duck read path -- known cross-backend gap, same shape as
   phase 12/13.  remove_session deletes duck asset rows
   explicitly. *)

let account_table = "account"

let account_columns =
  [ "id"; "email"; "url"; "access_token"; "refresh_token";
    "token_expiry"; "time_created"; "time_updated" ]

let account_init db =
  match create_table db account_table account_columns with
  | Ok () -> Ok ()
  | Error _ when find_table db account_table <> None -> Ok ()
  | Error _ as e -> e

type account_row = {
  ac_id : string;
  ac_email : string;
  ac_url : string;
  ac_access_token : string;
  ac_refresh_token : string;
  ac_token_expiry : int64 option;
  ac_created : int64;
  ac_updated : int64;
}

let account_cells r =
  [ Text r.ac_id; Text r.ac_email; Text r.ac_url;
    Text r.ac_access_token; Text r.ac_refresh_token;
    (match r.ac_token_expiry with
     | Some n -> Int n
     | None -> Null);
    Int r.ac_created; Int r.ac_updated ]

let account_row_of_cells = function
  | [ Text id; Text email; Text url; Text access; Text refresh;
      expiry; Int created; Int updated ] ->
      Some
        { ac_id = id; ac_email = email; ac_url = url;
          ac_access_token = access; ac_refresh_token = refresh;
          ac_token_expiry =
            (match expiry with Int n -> Some n | _ -> None);
          ac_created = created; ac_updated = updated }
  | _ -> None

let account_all_classified db =
  Result.map
    (List.filter_map account_row_of_cells)
    (select_all_classified db account_table)

let account_all db =
  match account_all_classified db with
  | Ok rows -> rows
  | Error _ -> []

let account_get_classified db id =
  keyed_first_classified db account_table "id" (Text id)
    (fun cells ->
      match account_row_of_cells cells with
      | Some r when r.ac_id = id -> Some r
      | _ -> None)
    (fun () ->
      Result.map
        (List.find_opt (fun r -> r.ac_id = id))
        (account_all_classified db))

let account_get db id =
  match account_get_classified db id with
  | Ok v -> v
  | Error _ -> None

let account_list_classified db =
  Result.map
    (List.sort (fun a b ->
         match Int64.compare a.ac_created b.ac_created with
         | 0 -> String.compare a.ac_id b.ac_id
         | n -> n))
    (account_all_classified db)

let account_list db =
  match account_list_classified db with
  | Ok rows -> rows
  | Error _ -> []

let account_insert db row =
  match check_cells (account_cells row) with
  | Error _ as e -> e
  | Ok () ->
      if account_get db row.ac_id <> None then
        Error ("UNIQUE constraint failed: account.id: " ^ row.ac_id)
      else insert db account_table (account_cells row)

let account_upsert db row =
  match check_cells (account_cells row) with
  | Error _ as e -> e
  | Ok () -> (
      match find_table db account_table with
      | None -> Error ("no such table: " ^ account_table)
      | Some t -> (
          match account_get db row.ac_id with
          | Some old ->
              map_rows_journal db t (fun cells ->
                  match account_row_of_cells cells with
                  | Some r when r.ac_id = row.ac_id ->
                      account_cells
                        { row with ac_created = old.ac_created }
                  | _ -> cells)
              |> Result.map (fun () -> ())
          | None -> insert db account_table (account_cells row)))

(* Phase 97: classified twins for the account /
   control_account domain writes.  Five of the plain
   writes swallow their internal getter: on a corrupt
   (or base-file-deleted) account table insert / upsert
   insert a duplicate id row (200 -> 201, time_created
   reset shape), control_account insert / upsert do the
   same for the (email, url) key, and
   control_account_set_active reports [Ok false] as if
   the target row were absent.  The twins refuse on the
   classified internal reads (kind at the raise site,
   historical message verbatim) and write nothing.  The
   plain forms keep their exact historical behaviour,
   swallowing included -- the twins are the safe shape.
   The two deletes did not swallow; their plain forms
   become string wrappers over the twins below. *)
let account_insert_classified db row =
  match check_cells_classified (account_cells row) with
  | Error _ as e -> e
  | Ok () -> (
      match account_get_classified db row.ac_id with
      | Error _ as e -> e
      | Ok (Some _) ->
          Error
            (classified Other_error
               ("UNIQUE constraint failed: account.id: " ^ row.ac_id))
      | Ok None -> insert_classified db account_table (account_cells row))

let account_upsert_classified db row =
  match check_cells_classified (account_cells row) with
  | Error _ as e -> e
  | Ok () -> (
      match find_table db account_table with
      | None ->
          Error (classified Other_error ("no such table: " ^ account_table))
      | Some t -> (
          match account_get_classified db row.ac_id with
          | Error _ as e -> e
          | Ok (Some old) ->
              map_rows_journal_classified db t (fun cells ->
                  match account_row_of_cells cells with
                  | Some r when r.ac_id = row.ac_id ->
                      account_cells { row with ac_created = old.ac_created }
                  | _ -> cells)
          | Ok None ->
              insert_classified db account_table (account_cells row)))

let account_delete_classified db id =
  Result.map (fun n -> n > 0)
    (delete_where_classified db account_table (fun row ->
         match account_row_of_cells row with
         | Some r -> r.ac_id = id
         | None -> false))

let account_delete db id =
  Result.map_error classified_error_to_string
    (account_delete_classified db id)

let control_account_table = "control_account"

let control_account_columns =
  [ "email"; "url"; "access_token"; "refresh_token";
    "token_expiry"; "active"; "time_created"; "time_updated" ]

let control_account_init db =
  match
    create_table db control_account_table control_account_columns
  with
  | Ok () -> Ok ()
  | Error _ when find_table db control_account_table <> None ->
      Ok ()
  | Error _ as e -> e

type control_account_row = {
  ca_email : string;
  ca_url : string;
  ca_access_token : string;
  ca_refresh_token : string;
  ca_token_expiry : int64 option;
  ca_active : int64;
  ca_created : int64;
  ca_updated : int64;
}

let control_account_cells r =
  [ Text r.ca_email; Text r.ca_url; Text r.ca_access_token;
    Text r.ca_refresh_token;
    (match r.ca_token_expiry with
     | Some n -> Int n
     | None -> Null);
    Int r.ca_active; Int r.ca_created; Int r.ca_updated ]

let control_account_row_of_cells = function
  | [ Text email; Text url; Text access; Text refresh; expiry;
      Int active; Int created; Int updated ] ->
      Some
        { ca_email = email; ca_url = url;
          ca_access_token = access; ca_refresh_token = refresh;
          ca_token_expiry =
            (match expiry with Int n -> Some n | _ -> None);
          ca_active = active; ca_created = created;
          ca_updated = updated }
  | _ -> None

let control_account_all_classified db =
  Result.map
    (List.filter_map control_account_row_of_cells)
    (select_all_classified db control_account_table)

let control_account_all db =
  match control_account_all_classified db with
  | Ok rows -> rows
  | Error _ -> []

let control_account_get_classified db email url =
  keyed_first_classified db control_account_table "email"
    (Text email)
    (fun cells ->
      match control_account_row_of_cells cells with
      | Some r when r.ca_email = email && r.ca_url = url -> Some r
      | _ -> None)
    (fun () ->
      Result.map
        (List.find_opt
           (fun r -> r.ca_email = email && r.ca_url = url))
        (control_account_all_classified db))

let control_account_get db email url =
  match control_account_get_classified db email url with
  | Ok v -> v
  | Error _ -> None

let control_account_list_classified db =
  Result.map
    (List.sort (fun a b ->
         match String.compare a.ca_email b.ca_email with
         | 0 -> String.compare a.ca_url b.ca_url
         | n -> n))
    (control_account_all_classified db)

let control_account_list db =
  match control_account_list_classified db with
  | Ok rows -> rows
  | Error _ -> []

let control_account_insert db row =
  match check_cells (control_account_cells row) with
  | Error _ as e -> e
  | Ok () ->
      if control_account_get db row.ca_email row.ca_url <> None
      then
        Error
          ("UNIQUE constraint failed: control_account.email, \
            control_account.url: " ^ row.ca_email)
      else
        insert db control_account_table (control_account_cells row)

let control_account_upsert db row =
  match check_cells (control_account_cells row) with
  | Error _ as e -> e
  | Ok () -> (
      match find_table db control_account_table with
      | None -> Error ("no such table: " ^ control_account_table)
      | Some t -> (
          match control_account_get db row.ca_email row.ca_url with
          | Some old ->
              map_rows_journal db t (fun cells ->
                  match control_account_row_of_cells cells with
                  | Some r
                    when r.ca_email = row.ca_email
                         && r.ca_url = row.ca_url ->
                      control_account_cells
                        { row with ca_created = old.ca_created }
                  | _ -> cells)
              |> Result.map (fun () -> ())
          | None ->
              insert db control_account_table
                (control_account_cells row)))

(* Exactly one active row: clear every row, then set the
   target.  Returns whether the target row exists. *)
let control_account_set_active db email url =
  match find_table db control_account_table with
  | None -> Error ("no such table: " ^ control_account_table)
  | Some t ->
      let matched =
        control_account_get db email url <> None
      in
      if not matched then Ok false
      else
        map_rows_journal db t (fun cells ->
            match control_account_row_of_cells cells with
            | Some r ->
                control_account_cells
                  { r with
                    ca_active =
                      (if r.ca_email = email && r.ca_url = url
                       then 1L
                       else 0L) }
            | None -> cells)
        |> Result.map (fun () -> matched)

let control_account_insert_classified db row =
  match check_cells_classified (control_account_cells row) with
  | Error _ as e -> e
  | Ok () -> (
      match control_account_get_classified db row.ca_email row.ca_url with
      | Error _ as e -> e
      | Ok (Some _) ->
          Error
            (classified Other_error
               ("UNIQUE constraint failed: control_account.email, \
                 control_account.url: " ^ row.ca_email))
      | Ok None ->
          insert_classified db control_account_table
            (control_account_cells row))

let control_account_upsert_classified db row =
  match check_cells_classified (control_account_cells row) with
  | Error _ as e -> e
  | Ok () -> (
      match find_table db control_account_table with
      | None ->
          Error
            (classified Other_error
               ("no such table: " ^ control_account_table))
      | Some t -> (
          match
            control_account_get_classified db row.ca_email row.ca_url
          with
          | Error _ as e -> e
          | Ok (Some old) ->
              map_rows_journal_classified db t (fun cells ->
                  match control_account_row_of_cells cells with
                  | Some r
                    when r.ca_email = row.ca_email
                         && r.ca_url = row.ca_url ->
                      control_account_cells
                        { row with ca_created = old.ca_created }
                  | _ -> cells)
          | Ok None ->
              insert_classified db control_account_table
                (control_account_cells row)))

let control_account_set_active_classified db email url =
  match find_table db control_account_table with
  | None ->
      Error
        (classified Other_error ("no such table: " ^ control_account_table))
  | Some t -> (
      match control_account_get_classified db email url with
      | Error _ as e -> e
      | Ok None -> Ok false
      | Ok (Some _) ->
          Result.map (fun () -> true)
            (map_rows_journal_classified db t (fun cells ->
                 match control_account_row_of_cells cells with
                 | Some r ->
                     control_account_cells
                       { r with
                         ca_active =
                           (if r.ca_email = email && r.ca_url = url
                            then 1L
                            else 0L) }
                 | None -> cells)))

let control_account_delete_classified db email url =
  Result.map (fun n -> n > 0)
    (delete_where_classified db control_account_table (fun row ->
         match control_account_row_of_cells row with
         | Some r -> r.ca_email = email && r.ca_url = url
         | None -> false))

let control_account_delete db email url =
  Result.map_error classified_error_to_string
    (control_account_delete_classified db email url)

let event_table = "event"

let event_columns =
  [ "id"; "aggregate_id"; "seq"; "created"; "type"; "data" ]

let event_init db =
  match create_table db event_table event_columns with
  | Ok () -> Ok ()
  | Error _ when find_table db event_table <> None -> Ok ()
  | Error _ as e -> e

type event_row = {
  ev_id : string;
  ev_aggregate_id : string;
  ev_seq : int64;
  ev_created : int64;
  ev_type : string;
  ev_data : string;
}

let event_cells r =
  [ Text r.ev_id; Text r.ev_aggregate_id; Int r.ev_seq;
    Int r.ev_created; Text r.ev_type; Text r.ev_data ]

let event_row_of_cells = function
  | [ Text id; Text aggregate; Int seq; Int created; Text type_;
      Text data ] ->
      Some
        { ev_id = id; ev_aggregate_id = aggregate; ev_seq = seq;
          ev_created = created; ev_type = type_; ev_data = data }
  | _ -> None

let event_all_classified db =
  Result.map (List.filter_map event_row_of_cells)
    (select_all_classified db event_table)

let event_all db =
  match event_all_classified db with
  | Ok rows -> rows
  | Error _ -> []

let event_get_classified db id =
  keyed_first_classified db event_table "id" (Text id)
    (fun cells ->
      match event_row_of_cells cells with
      | Some r when r.ev_id = id -> Some r
      | _ -> None)
    (fun () ->
      Result.map
        (List.find_opt (fun r -> r.ev_id = id))
        (event_all_classified db))

let event_get db id =
  match event_get_classified db id with
  | Ok v -> v
  | Error _ -> None

let event_list_aggregate_classified db aggregate_id =
  Result.map
    (fun rows ->
      rows
      |> List.filter (fun r -> r.ev_aggregate_id = aggregate_id)
      |> List.sort (fun a b ->
             match Int64.compare a.ev_seq b.ev_seq with
             | 0 -> String.compare a.ev_id b.ev_id
             | n -> n))
    (keyed_list_classified db event_table "aggregate_id"
       (Text aggregate_id) event_row_of_cells
       (fun () -> event_all_classified db))

let event_list_aggregate db aggregate_id =
  match event_list_aggregate_classified db aggregate_id with
  | Ok rows -> rows
  | Error _ -> []

let event_insert db row =
  match check_cells (event_cells row) with
  | Error _ as e -> e
  | Ok () ->
      if event_get db row.ev_id <> None then
        Error ("UNIQUE constraint failed: event.id: " ^ row.ev_id)
      else insert db event_table (event_cells row)

(* Phase 103: classified twins for the event /
   session_asset writes.  Two plain writes swallow the
   internal read failure and act on it: [event_insert]
   probes through the swallowing [event_get], so a corrupt
   segment reads as "no such id" and an existing id is
   blind-inserted as a duplicate (the aggregate FK parent
   read still stops the deleted-base shape, as a bare io
   string); [session_asset_put] probes through the
   swallowing [session_asset_get] and blind-inserts a
   duplicate id instead of replacing, same shape.  The
   other seven answer corrupt / io / no-table refusals as
   indistinguishable bare strings.  The twins probe
   through the classified getters and refuse on a failed
   read, writing nothing; kind at the raise site,
   historical message verbatim.  Plain forms keep their
   exact historical behaviour, swallowing included; the
   non-swallowing ones become the twins' string
   wrappers. *)

let event_insert_classified db row =
  match check_cells_classified (event_cells row) with
  | Error _ as e -> e
  | Ok () -> (
      match event_get_classified db row.ev_id with
      | Error _ as e -> e
      | Ok (Some _) ->
          Error
            (classified Other_error
               ("UNIQUE constraint failed: event.id: " ^ row.ev_id))
      | Ok None -> insert_classified db event_table (event_cells row))

let event_delete_classified db id =
  Result.map (fun n -> n > 0)
    (delete_where_classified db event_table (fun row ->
         match event_row_of_cells row with
         | Some r -> r.ev_id = id
         | None -> false))

let event_delete db id =
  Result.map_error classified_error_to_string
    (event_delete_classified db id)

let event_delete_aggregate_classified db aggregate_id =
  delete_where_classified db event_table (fun row ->
      match event_row_of_cells row with
      | Some r -> r.ev_aggregate_id = aggregate_id
      | None -> false)

let event_delete_aggregate db aggregate_id =
  Result.map_error classified_error_to_string
    (event_delete_aggregate_classified db aggregate_id)

(* v1_migration duck path (phase 20): clear every event row,
   mirroring the sqlite batched DELETE FROM event. *)
let event_delete_all_classified db =
  delete_where_classified db event_table (fun _ -> true)

let event_delete_all db =
  Result.map_error classified_error_to_string
    (event_delete_all_classified db)

let session_asset_table = "session_asset"

let session_asset_columns =
  [ "id"; "session_id"; "message_id"; "seq"; "position";
    "call_id"; "source"; "type"; "mime"; "name"; "key"; "blob_id";
    "path"; "environment_id"; "bytes"; "width"; "height";
    "duration_ms"; "text"; "time_created"; "time_updated" ]

let session_asset_init db =
  match create_table db session_asset_table session_asset_columns with
  | Ok () -> Ok ()
  | Error _ when find_table db session_asset_table <> None -> Ok ()
  | Error _ as e -> e

type session_asset_row = {
  sa_id : string;
  sa_session_id : string;
  sa_message_id : string;
  sa_seq : int64;
  sa_position : int64;
  sa_call_id : string option;
  sa_source : string;
  sa_type : string;
  sa_mime : string;
  sa_name : string option;
  sa_key : string;
  sa_blob_id : string option;
  sa_path : string option;
  sa_environment_id : string option;
  sa_bytes : int64 option;
  sa_width : int64 option;
  sa_height : int64 option;
  sa_duration_ms : int64 option;
  sa_text : string option;
  sa_created : int64;
  sa_updated : int64;
}

let session_asset_cells r =
  let opt = function Some s -> Text s | None -> Null in
  let opti = function Some n -> Int n | None -> Null in
  [ Text r.sa_id; Text r.sa_session_id; Text r.sa_message_id;
    Int r.sa_seq; Int r.sa_position; opt r.sa_call_id;
    Text r.sa_source; Text r.sa_type; Text r.sa_mime;
    opt r.sa_name; Text r.sa_key; opt r.sa_blob_id;
    opt r.sa_path; opt r.sa_environment_id; opti r.sa_bytes;
    opti r.sa_width; opti r.sa_height; opti r.sa_duration_ms;
    opt r.sa_text; Int r.sa_created; Int r.sa_updated ]

let session_asset_row_of_cells = function
  | [ Text id; Text session_id; Text message_id; Int seq;
      Int position; call_id; Text source; Text type_; Text mime;
      name; Text key; blob_id; path; environment_id; bytes;
      width; height; duration_ms; text; Int created;
      Int updated ] ->
      let opt = function Text s -> Some s | _ -> None in
      let opti = function Int n -> Some n | _ -> None in
      Some
        { sa_id = id; sa_session_id = session_id;
          sa_message_id = message_id; sa_seq = seq;
          sa_position = position; sa_call_id = opt call_id;
          sa_source = source; sa_type = type_; sa_mime = mime;
          sa_name = opt name; sa_key = key;
          sa_blob_id = opt blob_id; sa_path = opt path;
          sa_environment_id = opt environment_id;
          sa_bytes = opti bytes; sa_width = opti width;
          sa_height = opti height;
          sa_duration_ms = opti duration_ms; sa_text = opt text;
          sa_created = created; sa_updated = updated }
  | _ -> None

let session_asset_all_classified db =
  Result.map
    (List.filter_map session_asset_row_of_cells)
    (select_all_classified db session_asset_table)

let session_asset_all db =
  match session_asset_all_classified db with
  | Ok rows -> rows
  | Error _ -> []

let session_asset_get_classified db id =
  keyed_first_classified db session_asset_table "id" (Text id)
    (fun cells ->
      match session_asset_row_of_cells cells with
      | Some r when r.sa_id = id -> Some r
      | _ -> None)
    (fun () ->
      Result.map
        (List.find_opt (fun r -> r.sa_id = id))
        (session_asset_all_classified db))

let session_asset_get db id =
  match session_asset_get_classified db id with
  | Ok v -> v
  | Error _ -> None

let session_asset_list_session_classified db session_id =
  Result.map
    (fun rows ->
      rows
      |> List.filter (fun r -> r.sa_session_id = session_id)
      |> List.sort (fun a b ->
             match Int64.compare a.sa_seq b.sa_seq with
             | 0 -> (
                 match Int64.compare a.sa_position b.sa_position with
                 | 0 -> String.compare a.sa_id b.sa_id
                 | n -> n)
             | n -> n))
    (keyed_list_classified db session_asset_table "session_id"
       (Text session_id) session_asset_row_of_cells (fun () ->
         scan_list_by_classified db session_asset_table "session_id"
           session_id session_asset_row_of_cells))

let session_asset_list_session db session_id =
  match session_asset_list_session_classified db session_id with
  | Ok rows -> rows
  | Error _ -> []

(* INSERT OR REPLACE by id, like the asset_rows_sql scripts. *)
let session_asset_put db row =
  match check_cells (session_asset_cells row) with
  | Error _ as e -> e
  | Ok () -> (
      match find_table db session_asset_table with
      | None -> Error ("no such table: " ^ session_asset_table)
      | Some t -> (
          match session_asset_get db row.sa_id with
          | Some _ ->
              map_rows_journal db t (fun cells ->
                  match session_asset_row_of_cells cells with
                  | Some r when r.sa_id = row.sa_id ->
                      session_asset_cells row
                  | _ -> cells)
              |> Result.map (fun () -> ())
          | None ->
              insert db session_asset_table
                (session_asset_cells row)))

(* Phase 103 twins (see the event note above). *)
let session_asset_put_classified db row =
  match check_cells_classified (session_asset_cells row) with
  | Error _ as e -> e
  | Ok () -> (
      match find_table db session_asset_table with
      | None ->
          Error
            (classified Other_error
               ("no such table: " ^ session_asset_table))
      | Some t -> (
          match session_asset_get_classified db row.sa_id with
          | Error _ as e -> e
          | Ok (Some _) ->
              map_rows_journal_classified db t (fun cells ->
                  match session_asset_row_of_cells cells with
                  | Some r when r.sa_id = row.sa_id ->
                      session_asset_cells row
                  | _ -> cells)
          | Ok None ->
              insert_classified db session_asset_table
                (session_asset_cells row)))

let session_asset_delete_classified db id =
  Result.map (fun n -> n > 0)
    (delete_where_classified db session_asset_table (fun row ->
         match session_asset_row_of_cells row with
         | Some r -> r.sa_id = id
         | None -> false))

let session_asset_delete db id =
  Result.map_error classified_error_to_string
    (session_asset_delete_classified db id)

let session_asset_delete_session_classified db session_id =
  delete_where_classified db session_asset_table (fun row ->
      match session_asset_row_of_cells row with
      | Some r -> r.sa_session_id = session_id
      | None -> false)

let session_asset_delete_session db session_id =
  Result.map_error classified_error_to_string
    (session_asset_delete_session_classified db session_id)

let session_asset_delete_message_classified db message_id =
  delete_where_classified db session_asset_table (fun row ->
      match session_asset_row_of_cells row with
      | Some r -> r.sa_message_id = message_id
      | None -> false)

let session_asset_delete_message db message_id =
  Result.map_error classified_error_to_string
    (session_asset_delete_message_classified db message_id)

(* FK ON DELETE SET NULL compensation (phase 20): deleting a
   blob_v2 row nulls session_asset.blob_id instead of leaving
   it dangling.  Returns rows changed. *)
let session_asset_clear_blob_classified db blob_id =
  match find_table db session_asset_table with
  | None ->
      Error
        (classified Other_error ("no such table: " ^ session_asset_table))
  | Some t ->
      let changed = ref 0 in
      map_rows_journal_classified db t (fun cells ->
          match session_asset_row_of_cells cells with
          | Some r when r.sa_blob_id = Some blob_id ->
              incr changed;
              session_asset_cells { r with sa_blob_id = None }
          | _ -> cells)
      |> Result.map (fun () -> !changed)

let session_asset_clear_blob db blob_id =
  Result.map_error classified_error_to_string
    (session_asset_clear_blob_classified db blob_id)

(* ---- artifact / automation / blob family (phase 15) ----

   artifact (14 cols, id PK) and automation (23 cols, id PK):
   real callers in server_gap persist/delete/load (INSERT OR
   REPLACE + list order artifact time_updated DESC, id ASC;
   automation time_created ASC, id ASC).  automation_rewake's
   JOIN over automation/session_inbox/session_v2 still reads
   duck since phase 19.
   blob (7 cols, hash PK, data blob) and blob_ref (4 cols,
   (session_id,message_id,hash) PK): no OCaml SQL caller left
   (grep-verified; only schema/migrations), so the store
   module is the wiring point, like account in phase 14.
   blob.data is unbounded in sqlite; on duck it is a Text
   cell under the 1MiB cell bound -- over-bound puts error
   honestly and keep the old row, never truncate.
   blob_v2 (12 cols, id PK) and blob_ref_v2 (4 cols,
   (session_id,message_id,blob_id) PK): real callers in
   blob_store (find/write/list/update/remove/reclaim, now
   dispatching; bytes stay files under <data>/blobs/<hash>,
   only the catalog row moves) plus sqlite_store's
   blob_refs_sql message-append scripts, which still write
   sqlite -- duck blob_store reads miss those rows and the
   remove_session cleanup scripts likewise (known
   cross-backend gap, same shape as session_asset phase 14).
   FKs (blob_ref/blob_ref_v2 -> session_v2/blob/blob_v2
   CASCADE) are enforced at the raw row layer since phase 24;
   delete_session / delete_hash remain as explicit entry
   points. *)

let p15_init db table columns =
  match create_table db table columns with
  | Ok () -> Ok ()
  | Error _ when find_table db table <> None -> Ok ()
  | Error _ as e -> e

(* Phase 89: classified core for the p15 family getters
   (credential / env_secret here; other p15 domains keep
   the historical swallowing form until their own twins). *)
let p15_all_classified db table of_cells =
  Result.map (List.filter_map of_cells)
    (select_all_classified db table)

let p15_all db table of_cells =
  match p15_all_classified db table of_cells with
  | Ok rows -> rows
  | Error _ -> []

(* INSERT OR REPLACE by key predicate on cells; validate first
   so a rejected replace keeps the old row.  Phase 94:
   classified core (bound/no-table/FK refusals are
   [Other_error]; a lazy materialize keeps its corrupt/io
   kind); the string form is a wrapper returning the
   historical message byte-identically. *)
let p15_put_classified db table cells same_key =
  match check_cells_classified cells with
  | Error _ as e -> e
  | Ok () -> (
      match find_table db table with
      | None ->
          Error (classified Other_error ("no such table: " ^ table))
      | Some t -> (
          match materialize_classified t with
          | Error _ as e -> e
          | Ok () ->
              if List.exists same_key t.rows then
                map_rows_journal_classified db t (fun row ->
                    if same_key row then cells else row)
              else insert_classified db table cells))

let p15_put db table cells same_key =
  Result.map_error classified_error_to_string
    (p15_put_classified db table cells same_key)

(* Phase 104: classified core for p15_insert (the last
   string-only p15 core); bound/no-table/UNIQUE/FK refusals
   are [Other_error], a lazy materialize keeps its
   corrupt/io kind.  The string form is a wrapper returning
   the historical message byte-identically. *)
let p15_insert_classified db table cells same_key what =
  match check_cells_classified cells with
  | Error _ as e -> e
  | Ok () -> (
      match find_table db table with
      | None ->
          Error (classified Other_error ("no such table: " ^ table))
      | Some t -> (
          match materialize_classified t with
          | Error _ as e -> e
          | Ok () ->
              if List.exists same_key t.rows then
                Error
                  (classified Other_error
                     ("UNIQUE constraint failed: " ^ what))
              else insert_classified db table cells))

let p15_insert db table cells same_key what =
  Result.map_error classified_error_to_string
    (p15_insert_classified db table cells same_key what)

let p15_delete_classified db table pred =
  Result.map (fun n -> n > 0) (delete_where_classified db table pred)

let p15_delete db table pred =
  Result.map_error classified_error_to_string
    (p15_delete_classified db table pred)

let p15_opt = function Some s -> Text s | None -> Null
let p15_opti = function Some n -> Int n | None -> Null
let p15_unopt = function Text s -> Some s | _ -> None
let p15_unopti = function Int n -> Some n | _ -> None

(* ---- artifact ---- *)

let artifact_table = "artifact"

let artifact_columns =
  [ "id"; "project_id"; "session_id"; "directory"; "provider";
    "title"; "entry"; "url"; "visibility"; "destination";
    "manifest"; "receipt"; "time_created"; "time_updated" ]

let artifact_init db = p15_init db artifact_table artifact_columns

type artifact_row = {
  art_id : string;
  art_project_id : string;
  art_session_id : string option;
  art_directory : string;
  art_provider : string;
  art_title : string;
  art_entry : string;
  art_url : string;
  art_visibility : string option;
  art_destination : string option;
  art_manifest : string option;
  art_receipt : string option;
  art_created : int64;
  art_updated : int64;
}

let artifact_cells r =
  [ Text r.art_id; Text r.art_project_id; p15_opt r.art_session_id;
    Text r.art_directory; Text r.art_provider; Text r.art_title;
    Text r.art_entry; Text r.art_url; p15_opt r.art_visibility;
    p15_opt r.art_destination; p15_opt r.art_manifest;
    p15_opt r.art_receipt; Int r.art_created; Int r.art_updated ]

let artifact_row_of_cells = function
  | [ Text id; Text project_id; session_id; Text directory;
      Text provider; Text title; Text entry; Text url; visibility;
      destination; manifest; receipt; Int created; Int updated ] ->
      Some
        { art_id = id; art_project_id = project_id;
          art_session_id = p15_unopt session_id;
          art_directory = directory; art_provider = provider;
          art_title = title; art_entry = entry; art_url = url;
          art_visibility = p15_unopt visibility;
          art_destination = p15_unopt destination;
          art_manifest = p15_unopt manifest;
          art_receipt = p15_unopt receipt; art_created = created;
          art_updated = updated }
  | _ -> None

(* Phase 92: classified twins for the artifact /
   automation / blob-family getters below (kind at the
   raise site on the phase-88/89 cores; the option/list/
   bool forms keep their exact historical behaviour,
   swallowing included). *)
let artifact_all_classified db =
  p15_all_classified db artifact_table artifact_row_of_cells

let artifact_all db =
  match artifact_all_classified db with
  | Ok rows -> rows
  | Error _ -> []

let artifact_get_classified db id =
  keyed_first_classified db artifact_table "id" (Text id)
    (fun cells ->
      match artifact_row_of_cells cells with
      | Some r when r.art_id = id -> Some r
      | _ -> None)
    (fun () ->
      Result.map
        (List.find_opt (fun r -> r.art_id = id))
        (artifact_all_classified db))

let artifact_get db id =
  match artifact_get_classified db id with
  | Ok v -> v
  | Error _ -> None

(* server_gap load order: time_updated DESC, id ASC *)
let artifact_list_classified db =
  Result.map
    (List.sort (fun a b ->
         match Int64.compare b.art_updated a.art_updated with
         | 0 -> String.compare a.art_id b.art_id
         | n -> n))
    (artifact_all_classified db)

let artifact_list db =
  match artifact_list_classified db with
  | Ok rows -> rows
  | Error _ -> []

(* Phase 105: classified twins for the remaining p15
   domain writes (artifact / automation / blob / blob_ref /
   blob_v2 / blob_ref_v2 here, credential / env_secret
   below) on the phase-94/104 classified cores.  Kind at
   the raise site, historical message verbatim; the plain
   forms are string wrappers, except [blob_v2_update],
   whose plain form swallows its getter (corrupt / io /
   no-table all read as "no such row", [Ok false]) and
   keeps that exact shape -- its twin reads classified,
   refuses, and writes nothing. *)
let artifact_put_classified db row =
  p15_put_classified db artifact_table (artifact_cells row) (function
    | Text id :: _ -> id = row.art_id
    | _ -> false)

let artifact_put db row =
  Result.map_error classified_error_to_string
    (artifact_put_classified db row)

let artifact_delete_classified db id =
  p15_delete_classified db artifact_table (function
    | Text k :: _ -> k = id
    | _ -> false)

let artifact_delete db id =
  Result.map_error classified_error_to_string
    (artifact_delete_classified db id)

(* ---- automation ---- *)

let automation_table = "automation"

let automation_columns =
  [ "id"; "project_id"; "session_id"; "directory"; "name";
    "trigger"; "tz"; "action"; "status"; "next_due_at";
    "expires_at"; "run_count"; "failures"; "last_run_at";
    "last_message_id"; "last_outcome"; "last_output"; "timeout";
    "retry_at"; "state"; "event_position"; "time_created";
    "time_updated" ]

let automation_init db =
  p15_init db automation_table automation_columns

type automation_row = {
  aut_id : string;
  aut_project_id : string;
  aut_session_id : string option;
  aut_directory : string;
  aut_name : string;
  aut_trigger : string option;
  aut_tz : string;
  aut_action : string option;
  aut_status : string;
  aut_next_due_at : int64 option;
  aut_expires_at : int64 option;
  aut_run_count : int64;
  aut_failures : int64;
  aut_last_run_at : int64 option;
  aut_last_message_id : string option;
  aut_last_outcome : string option;
  aut_last_output : string option;
  aut_timeout : string option;
  aut_retry_at : int64 option;
  aut_state : string option;
  aut_event_position : string option;
  aut_created : int64;
  aut_updated : int64;
}

let automation_cells r =
  [ Text r.aut_id; Text r.aut_project_id; p15_opt r.aut_session_id;
    Text r.aut_directory; Text r.aut_name; p15_opt r.aut_trigger;
    Text r.aut_tz; p15_opt r.aut_action; Text r.aut_status;
    p15_opti r.aut_next_due_at; p15_opti r.aut_expires_at;
    Int r.aut_run_count; Int r.aut_failures;
    p15_opti r.aut_last_run_at; p15_opt r.aut_last_message_id;
    p15_opt r.aut_last_outcome; p15_opt r.aut_last_output;
    p15_opt r.aut_timeout; p15_opti r.aut_retry_at;
    p15_opt r.aut_state; p15_opt r.aut_event_position;
    Int r.aut_created; Int r.aut_updated ]

let automation_row_of_cells = function
  | [ Text id; Text project_id; session_id; Text directory;
      Text name; trigger; Text tz; action; Text status; next_due_at;
      expires_at; Int run_count; Int failures; last_run_at;
      last_message_id; last_outcome; last_output; timeout; retry_at;
      state; event_position; Int created; Int updated ] ->
      Some
        { aut_id = id; aut_project_id = project_id;
          aut_session_id = p15_unopt session_id;
          aut_directory = directory; aut_name = name;
          aut_trigger = p15_unopt trigger; aut_tz = tz;
          aut_action = p15_unopt action; aut_status = status;
          aut_next_due_at = p15_unopti next_due_at;
          aut_expires_at = p15_unopti expires_at;
          aut_run_count = run_count; aut_failures = failures;
          aut_last_run_at = p15_unopti last_run_at;
          aut_last_message_id = p15_unopt last_message_id;
          aut_last_outcome = p15_unopt last_outcome;
          aut_last_output = p15_unopt last_output;
          aut_timeout = p15_unopt timeout;
          aut_retry_at = p15_unopti retry_at;
          aut_state = p15_unopt state;
          aut_event_position = p15_unopt event_position;
          aut_created = created; aut_updated = updated }
  | _ -> None

let automation_all_classified db =
  p15_all_classified db automation_table automation_row_of_cells

let automation_all db =
  match automation_all_classified db with
  | Ok rows -> rows
  | Error _ -> []

let automation_get_classified db id =
  keyed_first_classified db automation_table "id" (Text id)
    (fun cells ->
      match automation_row_of_cells cells with
      | Some r when r.aut_id = id -> Some r
      | _ -> None)
    (fun () ->
      Result.map
        (List.find_opt (fun r -> r.aut_id = id))
        (automation_all_classified db))

let automation_get db id =
  match automation_get_classified db id with
  | Ok v -> v
  | Error _ -> None

(* server_gap load order: time_created ASC, id ASC *)
let automation_list_classified db =
  Result.map
    (List.sort (fun a b ->
         match Int64.compare a.aut_created b.aut_created with
         | 0 -> String.compare a.aut_id b.aut_id
         | n -> n))
    (automation_all_classified db)

let automation_list db =
  match automation_list_classified db with
  | Ok rows -> rows
  | Error _ -> []

let automation_put_classified db row =
  p15_put_classified db automation_table (automation_cells row) (function
    | Text id :: _ -> id = row.aut_id
    | _ -> false)

let automation_put db row =
  Result.map_error classified_error_to_string
    (automation_put_classified db row)

let automation_delete_classified db id =
  p15_delete_classified db automation_table (function
    | Text k :: _ -> k = id
    | _ -> false)

let automation_delete db id =
  Result.map_error classified_error_to_string
    (automation_delete_classified db id)

(* ---- blob (legacy, data inline) ---- *)

let blob_table = "blob"

let blob_columns =
  [ "hash"; "mime"; "bytes"; "width"; "height"; "data";
    "time_created" ]

let blob_init db = p15_init db blob_table blob_columns

type blob_row = {
  blo_hash : string;
  blo_mime : string;
  blo_bytes : int64;
  blo_width : int64 option;
  blo_height : int64 option;
  blo_data : string;
  blo_created : int64;
}

let blob_cells r =
  [ Text r.blo_hash; Text r.blo_mime; Int r.blo_bytes;
    p15_opti r.blo_width; p15_opti r.blo_height; Text r.blo_data;
    Int r.blo_created ]

let blob_row_of_cells = function
  | [ Text hash; Text mime; Int bytes; width; height; Text data;
      Int created ] ->
      Some
        { blo_hash = hash; blo_mime = mime; blo_bytes = bytes;
          blo_width = p15_unopti width;
          blo_height = p15_unopti height; blo_data = data;
          blo_created = created }
  | _ -> None

let blob_all_classified db =
  p15_all_classified db blob_table blob_row_of_cells

let blob_all db =
  match blob_all_classified db with
  | Ok rows -> rows
  | Error _ -> []

let blob_get_classified db hash =
  keyed_first_classified db blob_table "hash" (Text hash)
    (fun cells ->
      match blob_row_of_cells cells with
      | Some r when r.blo_hash = hash -> Some r
      | _ -> None)
    (fun () ->
      Result.map
        (List.find_opt (fun r -> r.blo_hash = hash))
        (blob_all_classified db))

let blob_get db hash =
  match blob_get_classified db hash with
  | Ok v -> v
  | Error _ -> None

let blob_list_classified db =
  Result.map
    (List.sort (fun a b ->
         match Int64.compare a.blo_created b.blo_created with
         | 0 -> String.compare a.blo_hash b.blo_hash
         | n -> n))
    (blob_all_classified db)

let blob_list db =
  match blob_list_classified db with
  | Ok rows -> rows
  | Error _ -> []

(* data over the 1MiB cell bound errors and keeps the old row *)
let blob_put_classified db row =
  p15_put_classified db blob_table (blob_cells row) (function
    | Text hash :: _ -> hash = row.blo_hash
    | _ -> false)

let blob_put db row =
  Result.map_error classified_error_to_string
    (blob_put_classified db row)

let blob_delete_classified db hash =
  p15_delete_classified db blob_table (function
    | Text k :: _ -> k = hash
    | _ -> false)

let blob_delete db hash =
  Result.map_error classified_error_to_string
    (blob_delete_classified db hash)

(* ---- blob_ref (legacy) ---- *)

let blob_ref_table = "blob_ref"

let blob_ref_columns =
  [ "session_id"; "message_id"; "hash"; "seq" ]

let blob_ref_init db = p15_init db blob_ref_table blob_ref_columns

type blob_ref_row = {
  bref_session_id : string;
  bref_message_id : string;
  bref_hash : string;
  bref_seq : int64;
}

let blob_ref_cells r =
  [ Text r.bref_session_id; Text r.bref_message_id;
    Text r.bref_hash; Int r.bref_seq ]

let blob_ref_row_of_cells = function
  | [ Text session_id; Text message_id; Text hash; Int seq ] ->
      Some
        { bref_session_id = session_id; bref_message_id = message_id;
          bref_hash = hash; bref_seq = seq }
  | _ -> None

let blob_ref_all_classified db =
  p15_all_classified db blob_ref_table blob_ref_row_of_cells

let blob_ref_all db =
  match blob_ref_all_classified db with
  | Ok rows -> rows
  | Error _ -> []

let blob_ref_list_session_classified db session_id =
  Result.map
    (fun rows ->
      rows
      |> List.filter (fun r -> r.bref_session_id = session_id)
      |> List.sort (fun a b ->
             match Int64.compare a.bref_seq b.bref_seq with
             | 0 -> (
                 match
                   String.compare a.bref_message_id b.bref_message_id
                 with
                 | 0 -> String.compare a.bref_hash b.bref_hash
                 | n -> n)
             | n -> n))
    (keyed_list_classified db blob_ref_table "session_id"
       (Text session_id) blob_ref_row_of_cells (fun () ->
         blob_ref_all_classified db))

let blob_ref_list_session db session_id =
  match blob_ref_list_session_classified db session_id with
  | Ok rows -> rows
  | Error _ -> []

let blob_ref_put_classified db row =
  p15_put_classified db blob_ref_table (blob_ref_cells row) (function
    | [ Text s; Text m; Text h; _ ] ->
        s = row.bref_session_id && m = row.bref_message_id
        && h = row.bref_hash
    | _ -> false)

let blob_ref_put db row =
  Result.map_error classified_error_to_string
    (blob_ref_put_classified db row)

let blob_ref_delete_classified db session_id message_id hash =
  p15_delete_classified db blob_ref_table (function
    | [ Text s; Text m; Text h; _ ] ->
        s = session_id && m = message_id && h = hash
    | _ -> false)

let blob_ref_delete db session_id message_id hash =
  Result.map_error classified_error_to_string
    (blob_ref_delete_classified db session_id message_id hash)

let blob_ref_delete_session_classified db session_id =
  delete_where_classified db blob_ref_table (function
    | Text s :: _ -> s = session_id
    | _ -> false)

let blob_ref_delete_session db session_id =
  Result.map_error classified_error_to_string
    (blob_ref_delete_session_classified db session_id)

let blob_ref_delete_hash_classified db hash =
  delete_where_classified db blob_ref_table (function
    | [ _; _; Text h; _ ] -> h = hash
    | _ -> false)

let blob_ref_delete_hash db hash =
  Result.map_error classified_error_to_string
    (blob_ref_delete_hash_classified db hash)

(* ---- blob_v2 (catalog; bytes stay files) ---- *)

let blob_v2_table = "blob_v2"

let blob_v2_columns =
  [ "id"; "session_id"; "hash"; "mime"; "bytes"; "name"; "width";
    "height"; "duration_ms"; "metadata"; "time_created";
    "time_updated" ]

let blob_v2_init db = p15_init db blob_v2_table blob_v2_columns

type blob_v2_row = {
  bv2_id : string;
  bv2_session_id : string option;
  bv2_hash : string;
  bv2_mime : string;
  bv2_bytes : int64;
  bv2_name : string option;
  bv2_width : int64 option;
  bv2_height : int64 option;
  bv2_duration_ms : int64 option;
  bv2_metadata : string option;
  bv2_created : int64;
  bv2_updated : int64;
}

let blob_v2_cells r =
  [ Text r.bv2_id; p15_opt r.bv2_session_id; Text r.bv2_hash;
    Text r.bv2_mime; Int r.bv2_bytes; p15_opt r.bv2_name;
    p15_opti r.bv2_width; p15_opti r.bv2_height;
    p15_opti r.bv2_duration_ms; p15_opt r.bv2_metadata;
    Int r.bv2_created; Int r.bv2_updated ]

let blob_v2_row_of_cells = function
  | [ Text id; session_id; Text hash; Text mime; Int bytes; name;
      width; height; duration_ms; metadata; Int created;
      Int updated ] ->
      Some
        { bv2_id = id; bv2_session_id = p15_unopt session_id;
          bv2_hash = hash; bv2_mime = mime; bv2_bytes = bytes;
          bv2_name = p15_unopt name; bv2_width = p15_unopti width;
          bv2_height = p15_unopti height;
          bv2_duration_ms = p15_unopti duration_ms;
          bv2_metadata = p15_unopt metadata; bv2_created = created;
          bv2_updated = updated }
  | _ -> None

let blob_v2_all_classified db =
  p15_all_classified db blob_v2_table blob_v2_row_of_cells

let blob_v2_all db =
  match blob_v2_all_classified db with
  | Ok rows -> rows
  | Error _ -> []

let blob_v2_get_classified db id =
  keyed_first_classified db blob_v2_table "id" (Text id)
    (fun cells ->
      match blob_v2_row_of_cells cells with
      | Some r when r.bv2_id = id -> Some r
      | _ -> None)
    (fun () ->
      Result.map
        (List.find_opt (fun r -> r.bv2_id = id))
        (blob_v2_all_classified db))

let blob_v2_get db id =
  match blob_v2_get_classified db id with
  | Ok v -> v
  | Error _ -> None

(* blob_store list order: time_created DESC, id ASC *)
let blob_v2_list_classified db =
  Result.map
    (List.sort (fun a b ->
         match Int64.compare b.bv2_created a.bv2_created with
         | 0 -> String.compare a.bv2_id b.bv2_id
         | n -> n))
    (blob_v2_all_classified db)

let blob_v2_list db =
  match blob_v2_list_classified db with
  | Ok rows -> rows
  | Error _ -> []

let blob_v2_insert_classified db row =
  p15_insert_classified db blob_v2_table (blob_v2_cells row)
    (function Text id :: _ -> id = row.bv2_id | _ -> false)
    ("blob_v2.id: " ^ row.bv2_id)

let blob_v2_insert db row =
  Result.map_error classified_error_to_string
    (blob_v2_insert_classified db row)

let blob_v2_put_classified db row =
  p15_put_classified db blob_v2_table (blob_v2_cells row) (function
    | Text id :: _ -> id = row.bv2_id
    | _ -> false)

let blob_v2_put db row =
  Result.map_error classified_error_to_string
    (blob_v2_put_classified db row)

(* blob_store update: name/metadata when given, time_updated
   always; returns whether the row exists.  Phase 105: the
   classified twin reads through the classified getter and
   refuses (writing nothing) where the plain form below
   swallows the getter error as "no such row" ([Ok false]
   on corrupt / io / no-table alike, historical shape
   pinned by test). *)
let blob_v2_update_classified db id ~name ~metadata ~updated =
  match blob_v2_get_classified db id with
  | Error _ as e -> e
  | Ok None -> Ok false
  | Ok (Some old) ->
      let row =
        { old with
          bv2_name =
            (match name with Some _ -> name | None -> old.bv2_name);
          bv2_metadata =
            (match metadata with
             | Some _ -> metadata
             | None -> old.bv2_metadata);
          bv2_updated = updated }
      in
      Result.map (fun () -> true) (blob_v2_put_classified db row)

let blob_v2_update db id ~name ~metadata ~updated =
  match blob_v2_get db id with
  | None -> Ok false
  | Some old ->
      let row =
        { old with
          bv2_name =
            (match name with Some _ -> name | None -> old.bv2_name);
          bv2_metadata =
            (match metadata with
             | Some _ -> metadata
             | None -> old.bv2_metadata);
          bv2_updated = updated }
      in
      Result.map (fun () -> true) (blob_v2_put db row)

let blob_v2_delete_classified db id =
  p15_delete_classified db blob_v2_table (function
    | Text k :: _ -> k = id
    | _ -> false)

let blob_v2_delete db id =
  Result.map_error classified_error_to_string
    (blob_v2_delete_classified db id)

(* Covering-meta path does not read row bytes, so row
   corruption stays invisible there (phase-88
   session_v2_exists visibility, unchanged). *)
let blob_v2_hash_exists_classified db hash =
  match
    keyed_meta_classified_opt db blob_v2_table "hash" (Text hash)
  with
  | Some result ->
      Result.map
        (List.exists (fun m ->
             (* shape-checked, as the parsed scan defines it *)
             match m.meta_cells with
             | [ Meta_text_len _; _; Meta_text_len _;
                 Meta_text_len _; Meta_int _; _; _; _; _; _;
                 Meta_int _; Meta_int _ ] ->
                 true
             | _ -> false))
        result
  | None ->
      Result.map
        (List.exists (fun r -> r.bv2_hash = hash))
        (blob_v2_all_classified db)

let blob_v2_hash_exists db hash =
  match blob_v2_hash_exists_classified db hash with
  | Ok v -> v
  | Error _ -> false

(* ---- blob_ref_v2 ---- *)

let blob_ref_v2_table = "blob_ref_v2"

let blob_ref_v2_columns =
  [ "session_id"; "message_id"; "blob_id"; "seq" ]

let blob_ref_v2_init db =
  p15_init db blob_ref_v2_table blob_ref_v2_columns

type blob_ref_v2_row = {
  br2_session_id : string;
  br2_message_id : string;
  br2_blob_id : string;
  br2_seq : int64;
}

let blob_ref_v2_cells r =
  [ Text r.br2_session_id; Text r.br2_message_id;
    Text r.br2_blob_id; Int r.br2_seq ]

let blob_ref_v2_row_of_cells = function
  | [ Text session_id; Text message_id; Text blob_id; Int seq ] ->
      Some
        { br2_session_id = session_id; br2_message_id = message_id;
          br2_blob_id = blob_id; br2_seq = seq }
  | _ -> None

let blob_ref_v2_all_classified db =
  p15_all_classified db blob_ref_v2_table blob_ref_v2_row_of_cells

let blob_ref_v2_all db =
  match blob_ref_v2_all_classified db with
  | Ok rows -> rows
  | Error _ -> []

let blob_ref_v2_list_session_classified db session_id =
  Result.map
    (fun rows ->
      rows
      |> List.filter (fun r -> r.br2_session_id = session_id)
      |> List.sort (fun a b ->
             match Int64.compare a.br2_seq b.br2_seq with
             | 0 -> (
                 match
                   String.compare a.br2_message_id b.br2_message_id
                 with
                 | 0 -> String.compare a.br2_blob_id b.br2_blob_id
                 | n -> n)
             | n -> n))
    (keyed_list_classified db blob_ref_v2_table "session_id"
       (Text session_id) blob_ref_v2_row_of_cells (fun () ->
         scan_list_by_classified db blob_ref_v2_table "session_id"
           session_id blob_ref_v2_row_of_cells))

let blob_ref_v2_list_session db session_id =
  match blob_ref_v2_list_session_classified db session_id with
  | Ok rows -> rows
  | Error _ -> []

(* Covering-meta visibility as [blob_v2_hash_exists]. *)
let blob_ref_v2_exists_blob_classified db blob_id =
  match
    keyed_meta_classified_opt db blob_ref_v2_table "blob_id"
      (Text blob_id)
  with
  | Some result ->
      Result.map
        (List.exists (fun m ->
             match m.meta_cells with
             | [ Meta_text_len _; Meta_text_len _; Meta_text_len _;
                 Meta_int _ ] ->
                 true
             | _ -> false))
        result
  | None ->
      Result.map
        (List.exists (fun r -> r.br2_blob_id = blob_id))
        (blob_ref_v2_all_classified db)

let blob_ref_v2_exists_blob db blob_id =
  match blob_ref_v2_exists_blob_classified db blob_id with
  | Ok v -> v
  | Error _ -> false

let blob_ref_v2_put_classified db row =
  p15_put_classified db blob_ref_v2_table (blob_ref_v2_cells row) (function
    | [ Text s; Text m; Text b; _ ] ->
        s = row.br2_session_id && m = row.br2_message_id
        && b = row.br2_blob_id
    | _ -> false)

let blob_ref_v2_put db row =
  Result.map_error classified_error_to_string
    (blob_ref_v2_put_classified db row)

let blob_ref_v2_delete_classified db session_id message_id blob_id =
  p15_delete_classified db blob_ref_v2_table (function
    | [ Text s; Text m; Text b; _ ] ->
        s = session_id && m = message_id && b = blob_id
    | _ -> false)

let blob_ref_v2_delete db session_id message_id blob_id =
  Result.map_error classified_error_to_string
    (blob_ref_v2_delete_classified db session_id message_id blob_id)

let blob_ref_v2_delete_session_classified db session_id =
  delete_where_classified db blob_ref_v2_table (function
    | Text s :: _ -> s = session_id
    | _ -> false)

let blob_ref_v2_delete_session db session_id =
  Result.map_error classified_error_to_string
    (blob_ref_v2_delete_session_classified db session_id)

let blob_ref_v2_delete_blob_classified db blob_id =
  delete_where_classified db blob_ref_v2_table (function
    | [ _; _; Text b; _ ] -> b = blob_id
    | _ -> false)

let blob_ref_v2_delete_blob db blob_id =
  Result.map_error classified_error_to_string
    (blob_ref_v2_delete_blob_classified db blob_id)


(* ---- codemode_repl family (phase 16) ---- *)

let codemode_repl_blob_table = "codemode_repl_blob"
let codemode_repl_blob_columns = [ "hash"; "bytes"; "data" ]
let codemode_repl_blob_init db =
  p15_init db codemode_repl_blob_table codemode_repl_blob_columns

type codemode_repl_blob_row = {
  crb_hash : string; crb_bytes : int64; crb_data : string;
}

let codemode_repl_blob_cells r =
  [ Text r.crb_hash; Int r.crb_bytes; Text r.crb_data ]

let codemode_repl_blob_row_of_cells = function
  | [ Text hash; Int bytes; Text data ] ->
      Some { crb_hash = hash; crb_bytes = bytes; crb_data = data }
  | _ -> None

(* Phase 93: classified twins for the codemode_repl
   getters below (kind at the raise site on the
   phase-88/89 cores; the option/list forms keep their
   exact historical behaviour, swallowing included).
   This closes the domain-getter classified series:
   every *_all/_get/_list domain getter now has a twin. *)
let codemode_repl_blob_all_classified db =
  p15_all_classified db codemode_repl_blob_table
    codemode_repl_blob_row_of_cells

let codemode_repl_blob_all db =
  match codemode_repl_blob_all_classified db with
  | Ok rows -> rows
  | Error _ -> []

let codemode_repl_blob_get_classified db hash =
  keyed_first_classified db codemode_repl_blob_table "hash"
    (Text hash)
    (fun cells ->
      match codemode_repl_blob_row_of_cells cells with
      | Some r when r.crb_hash = hash -> Some r
      | _ -> None)
    (fun () ->
      Result.map
        (List.find_opt (fun r -> r.crb_hash = hash))
        (codemode_repl_blob_all_classified db))

let codemode_repl_blob_get db hash =
  match codemode_repl_blob_get_classified db hash with
  | Ok v -> v
  | Error _ -> None

let codemode_repl_blob_list_classified db =
  Result.map
    (List.sort (fun a b -> String.compare a.crb_hash b.crb_hash))
    (codemode_repl_blob_all_classified db)

let codemode_repl_blob_list db =
  match codemode_repl_blob_list_classified db with
  | Ok rows -> rows
  | Error _ -> []

(* Phase 94: classified twins for the codemode_repl
   writes below.  The plain forms keep their exact
   historical behaviour, internal-getter swallowing
   included: on a corrupt ref table the plain
   [codemode_repl_blob_delete_unreferenced] still reads
   "no references" and deletes every blob, the plain
   copy still copies nothing and reports [Ok], and the
   plain ref put still inserts a duplicate.  The
   classified twins instead refuse on the classified
   internal read (kind at the raise site, historical
   message verbatim) and write nothing.  Callers that
   need the safe shape migrate to the twins; the plain
   forms are not silently redefined. *)

(* data over the cell bound errors and keeps the old row *)
let codemode_repl_blob_put_classified db row =
  p15_put_classified db codemode_repl_blob_table
    (codemode_repl_blob_cells row)
    (function Text hash :: _ -> hash = row.crb_hash | _ -> false)

let codemode_repl_blob_put db row =
  Result.map_error classified_error_to_string
    (codemode_repl_blob_put_classified db row)

let codemode_repl_blob_delete_classified db hash =
  p15_delete_classified db codemode_repl_blob_table (function
    | Text k :: _ -> k = hash
    | _ -> false)

let codemode_repl_blob_delete db hash =
  Result.map_error classified_error_to_string
    (codemode_repl_blob_delete_classified db hash)

let codemode_repl_blob_ref_table = "codemode_repl_blob_ref"
let codemode_repl_blob_ref_columns = [ "session_id"; "hash" ]
let codemode_repl_blob_ref_init db =
  p15_init db codemode_repl_blob_ref_table
    codemode_repl_blob_ref_columns

type codemode_repl_blob_ref_row = {
  crr_session_id : string; crr_hash : string;
}

let codemode_repl_blob_ref_cells r =
  [ Text r.crr_session_id; Text r.crr_hash ]

let codemode_repl_blob_ref_row_of_cells = function
  | [ Text session_id; Text hash ] ->
      Some { crr_session_id = session_id; crr_hash = hash }
  | _ -> None

let codemode_repl_blob_ref_all_classified db =
  p15_all_classified db codemode_repl_blob_ref_table
    codemode_repl_blob_ref_row_of_cells

let codemode_repl_blob_ref_all db =
  match codemode_repl_blob_ref_all_classified db with
  | Ok rows -> rows
  | Error _ -> []

let codemode_repl_blob_ref_list_session_classified db session_id =
  Result.map
    (fun rows ->
      rows
      |> List.filter (fun r -> r.crr_session_id = session_id)
      |> List.sort (fun a b -> String.compare a.crr_hash b.crr_hash))
    (keyed_list_classified db codemode_repl_blob_ref_table
       "session_id" (Text session_id)
       codemode_repl_blob_ref_row_of_cells (fun () ->
         codemode_repl_blob_ref_all_classified db))

let codemode_repl_blob_ref_list_session db session_id =
  match
    codemode_repl_blob_ref_list_session_classified db session_id
  with
  | Ok rows -> rows
  | Error _ -> []

(* INSERT OR IGNORE by (session_id, hash).  The classified
   twin refuses when the existence read fails instead of
   inserting blind (the plain form below still does). *)
let codemode_repl_blob_ref_put_classified db row =
  Result.bind (codemode_repl_blob_ref_all_classified db)
    (fun rows ->
      if
        List.exists
          (fun r ->
            r.crr_session_id = row.crr_session_id
            && r.crr_hash = row.crr_hash)
          rows
      then Ok ()
      else
        insert_classified db codemode_repl_blob_ref_table
          (codemode_repl_blob_ref_cells row))

let codemode_repl_blob_ref_put db row =
  if
    List.exists
      (fun r ->
        r.crr_session_id = row.crr_session_id
        && r.crr_hash = row.crr_hash)
      (codemode_repl_blob_ref_all db)
  then Ok ()
  else
    insert db codemode_repl_blob_ref_table
      (codemode_repl_blob_ref_cells row)

let codemode_repl_blob_ref_delete_session_classified db session_id =
  delete_where_classified db codemode_repl_blob_ref_table (function
    | Text s :: _ -> s = session_id
    | _ -> false)

let codemode_repl_blob_ref_delete_session db session_id =
  Result.map_error classified_error_to_string
    (codemode_repl_blob_ref_delete_session_classified db session_id)

(* The classified twin refuses when the source read fails
   instead of copying nothing and reporting [Ok] (the plain
   form below still does). *)
let codemode_repl_blob_ref_copy_session_classified db ~source_id
    ~target_id =
  Result.bind
    (codemode_repl_blob_ref_list_session_classified db source_id)
    (fun rows ->
      List.fold_left
        (fun acc r ->
          Result.bind acc (fun () ->
              codemode_repl_blob_ref_put_classified db
                { crr_session_id = target_id; crr_hash = r.crr_hash }))
        (Ok ()) rows)

let codemode_repl_blob_ref_copy_session db ~source_id ~target_id =
  codemode_repl_blob_ref_list_session db source_id
  |> List.fold_left
       (fun acc r ->
         Result.bind acc (fun () ->
             codemode_repl_blob_ref_put db
               { crr_session_id = target_id; crr_hash = r.crr_hash }))
       (Ok ())

(* GC: blob rows no ref names any more.  The classified
   twin refuses when the ref read fails and deletes
   nothing; the plain form below still reads a failed ref
   table as "no references" and deletes every blob. *)
let codemode_repl_blob_delete_unreferenced_classified db =
  Result.bind (codemode_repl_blob_ref_all_classified db)
    (fun refs ->
      let referenced = List.map (fun r -> r.crr_hash) refs in
      delete_where_classified db codemode_repl_blob_table (function
        | Text hash :: _ -> not (List.mem hash referenced)
        | _ -> false))

let codemode_repl_blob_delete_unreferenced db =
  let referenced =
    List.map (fun r -> r.crr_hash) (codemode_repl_blob_ref_all db)
  in
  delete_where db codemode_repl_blob_table (function
    | Text hash :: _ -> not (List.mem hash referenced)
    | _ -> false)

let codemode_repl_session_table = "codemode_repl_session"

let codemode_repl_session_columns =
  [ "session_id"; "visible_seq"; "root_blob"; "bytes"; "metadata";
    "time_updated" ]

let codemode_repl_session_init db =
  p15_init db codemode_repl_session_table
    codemode_repl_session_columns

type codemode_repl_session_row = {
  crs_session_id : string;
  crs_visible_seq : int64;
  crs_root_blob : string;
  crs_bytes : int64;
  crs_metadata : string option;
  crs_updated : int64;
}

let codemode_repl_session_cells r =
  [ Text r.crs_session_id; Int r.crs_visible_seq;
    Text r.crs_root_blob; Int r.crs_bytes; p15_opt r.crs_metadata;
    Int r.crs_updated ]

let codemode_repl_session_row_of_cells = function
  | [ Text session_id; Int visible_seq; Text root_blob; Int bytes;
      metadata; Int updated ] ->
      Some
        { crs_session_id = session_id;
          crs_visible_seq = visible_seq; crs_root_blob = root_blob;
          crs_bytes = bytes; crs_metadata = p15_unopt metadata;
          crs_updated = updated }
  | _ -> None

let codemode_repl_session_all_classified db =
  p15_all_classified db codemode_repl_session_table
    codemode_repl_session_row_of_cells

let codemode_repl_session_all db =
  match codemode_repl_session_all_classified db with
  | Ok rows -> rows
  | Error _ -> []

let codemode_repl_session_get_classified db session_id =
  keyed_first_classified db codemode_repl_session_table
    "session_id" (Text session_id)
    (fun cells ->
      match codemode_repl_session_row_of_cells cells with
      | Some r when r.crs_session_id = session_id -> Some r
      | _ -> None)
    (fun () ->
      Result.map
        (List.find_opt (fun r -> r.crs_session_id = session_id))
        (codemode_repl_session_all_classified db))

let codemode_repl_session_get db session_id =
  match codemode_repl_session_get_classified db session_id with
  | Ok v -> v
  | Error _ -> None

let codemode_repl_session_list_classified db =
  Result.map
    (List.sort (fun a b ->
         String.compare a.crs_session_id b.crs_session_id))
    (codemode_repl_session_all_classified db)

let codemode_repl_session_list db =
  match codemode_repl_session_list_classified db with
  | Ok rows -> rows
  | Error _ -> []

(* repl commit upsert: visible_seq never moves backwards;
   root_blob over the cell bound errors, old row kept.  The
   classified twin refuses when the old-row read fails, so
   the monotonic guard is never silently unguarded; the
   plain form below still swallows that read (its put then
   usually fails on materialize, but an index-only failure
   would let visible_seq move backwards). *)
let codemode_repl_session_commit_classified db row =
  Result.bind
    (codemode_repl_session_get_classified db row.crs_session_id)
    (fun old ->
      let row =
        match old with
        | Some old when old.crs_visible_seq > row.crs_visible_seq ->
            { row with crs_visible_seq = old.crs_visible_seq }
        | _ -> row
      in
      p15_put_classified db codemode_repl_session_table
        (codemode_repl_session_cells row)
        (function
          | Text id :: _ -> id = row.crs_session_id | _ -> false))

let codemode_repl_session_commit db row =
  let row =
    match codemode_repl_session_get db row.crs_session_id with
    | Some old when old.crs_visible_seq > row.crs_visible_seq ->
        { row with crs_visible_seq = old.crs_visible_seq }
    | _ -> row
  in
  p15_put db codemode_repl_session_table
    (codemode_repl_session_cells row)
    (function Text id :: _ -> id = row.crs_session_id | _ -> false)

(* fork copy: exact row under the target id *)
let codemode_repl_session_put_classified db row =
  p15_put_classified db codemode_repl_session_table
    (codemode_repl_session_cells row)
    (function Text id :: _ -> id = row.crs_session_id | _ -> false)

let codemode_repl_session_put db row =
  Result.map_error classified_error_to_string
    (codemode_repl_session_put_classified db row)

let codemode_repl_session_delete_classified db session_id =
  p15_delete_classified db codemode_repl_session_table (function
    | Text k :: _ -> k = session_id
    | _ -> false)

let codemode_repl_session_delete db session_id =
  Result.map_error classified_error_to_string
    (codemode_repl_session_delete_classified db session_id)

(* ---- session_part (phase 17) ----

   session_part(message_id, session_id, ordinal, type, call_id,
   time_created, time_updated, data), PK (message_id, ordinal);
   FKs message_id -> session_message(id) and session_id ->
   session_v2(id), both ON DELETE CASCADE in sqlite, are not
   enforced here: delete_message / delete_session in
   sqlite_store (and Session_part_store) are the explicit
   compensations, like codemode_repl in phase 16.  Real SQL
   callers are sqlite_store's message paths (append/update/
   save split assistant parts into rows, envelope keeps
   content: []; decode merges rows ahead of inline content;
   delete/remove clean up), stats_tools' tool union and
   session_search's FTS view/triggers (both still sqlite;
   the duck degraded scan reads part rows directly).
   Phase 6 stored assistant parts inline in session_message
   data with no part rows; phase 17 writes split rows exactly
   like sqlite, and decode still merges inline content after
   part rows, so pre-phase-17 duck rows stay readable and are
   rewritten split on the next update/save.  data is unbounded
   text in sqlite; on duck it is a Text cell under the 1MiB
   cell bound -- over-bound writes error honestly and keep
   the old rows, never truncate. *)

let session_part_table = "session_part"

let session_part_columns =
  [ "message_id"; "session_id"; "ordinal"; "type"; "call_id";
    "time_created"; "time_updated"; "data" ]

let session_part_init db =
  p15_init db session_part_table session_part_columns

type session_part_row = {
  sp_message_id : string;
  sp_session_id : string;
  sp_ordinal : int;
  sp_type : string;
  sp_call_id : string option;
  sp_created : int64;
  sp_updated : int64;
  sp_data : string;
}

let session_part_cells r =
  [ Text r.sp_message_id; Text r.sp_session_id;
    Int (Int64.of_int r.sp_ordinal); Text r.sp_type;
    p15_opt r.sp_call_id; Int r.sp_created; Int r.sp_updated;
    Text r.sp_data ]

let session_part_row_of_cells = function
  | [ Text message_id; Text session_id; Int ordinal; Text type_;
      call_id; Int created; Int updated; Text data ] ->
      Some
        { sp_message_id = message_id; sp_session_id = session_id;
          sp_ordinal = Int64.to_int ordinal; sp_type = type_;
          sp_call_id = p15_unopt call_id; sp_created = created;
          sp_updated = updated; sp_data = data }
  | _ -> None

let session_part_all_classified db =
  p15_all_classified db session_part_table session_part_row_of_cells

let session_part_all db =
  match session_part_all_classified db with
  | Ok rows -> rows
  | Error _ -> []

(* Header row count only: no segment is read, so segment
   corruption / a deleted base file stay invisible here
   (the count still answers); the classified form only
   separates a missing table from a genuinely empty one. *)
let session_part_count_classified db =
  match find_table db session_part_table with
  | None ->
      Error
        (classified Other_error
           ("no such table: " ^ session_part_table))
  | Some t -> Ok t.row_count

let session_part_count db =
  match session_part_count_classified db with
  | Ok n -> n
  | Error _ -> 0

let session_part_same_pk row = function
  | Text message_id :: _ :: Int ordinal :: _ ->
      message_id = row.sp_message_id
      && Int64.to_int ordinal = row.sp_ordinal
  | _ -> false

let session_part_get_classified db message_id ordinal =
  keyed_first_classified db session_part_table "message_id"
    (Text message_id)
    (fun cells ->
      match session_part_row_of_cells cells with
      | Some r
        when r.sp_message_id = message_id && r.sp_ordinal = ordinal ->
          Some r
      | _ -> None)
    (fun () ->
      Result.map
        (List.find_opt
           (fun r ->
             r.sp_message_id = message_id && r.sp_ordinal = ordinal))
        (session_part_all_classified db))

let session_part_get db message_id ordinal =
  match session_part_get_classified db message_id ordinal with
  | Ok v -> v
  | Error _ -> None

(* decode order: ordinal ASC for one message *)
let session_part_list_message_classified db message_id =
  Result.map
    (fun rows ->
      rows
      |> List.filter (fun r -> r.sp_message_id = message_id)
      |> List.sort (fun a b -> compare a.sp_ordinal b.sp_ordinal))
    (keyed_list_classified db session_part_table "message_id"
       (Text message_id) session_part_row_of_cells (fun () ->
         scan_list_by_classified db session_part_table "message_id"
           message_id session_part_row_of_cells))

let session_part_list_message db message_id =
  match session_part_list_message_classified db message_id with
  | Ok rows -> rows
  | Error _ -> []

(* index order (session_id, message_id, ordinal) *)
let session_part_list_session_classified db session_id =
  Result.map
    (fun rows ->
      rows
      |> List.filter (fun r -> r.sp_session_id = session_id)
      |> List.sort (fun a b ->
             match String.compare a.sp_message_id b.sp_message_id with
             | 0 -> compare a.sp_ordinal b.sp_ordinal
             | n -> n))
    (keyed_list_classified db session_part_table "session_id"
       (Text session_id) session_part_row_of_cells (fun () ->
         scan_list_by_classified db session_part_table "session_id"
           session_id session_part_row_of_cells))

let session_part_list_session db session_id =
  match session_part_list_session_classified db session_id with
  | Ok rows -> rows
  | Error _ -> []

let session_part_list_classified db =
  Result.map
    (List.sort (fun a b ->
         match String.compare a.sp_session_id b.sp_session_id with
         | 0 -> (
             match String.compare a.sp_message_id b.sp_message_id with
             | 0 -> compare a.sp_ordinal b.sp_ordinal
             | n -> n)
         | n -> n))
    (session_part_all_classified db)

let session_part_list db =
  match session_part_list_classified db with
  | Ok rows -> rows
  | Error _ -> []

(* Phase 104: session_part domain-write classified twins.
   Kind at the raise site, historical message verbatim.
   Two plain forms keep swallowing shapes the twins refuse:
   [session_part_insert_unchecked] appends to the lazy
   overlay without materializing its own table, so a
   corrupt segment (or a duplicate PK) still answers Ok;
   [session_part_replace_message] counts old rows through
   the swallowing list getter.  Their twins materialize /
   read classified first and write nothing on failure.
   The other five plain forms are string wrappers of the
   twins, byte-identical messages. *)

(* plain INSERT (part_insert_sql): duplicate PK is an honest
   error, over-bound data errors and writes nothing *)
let session_part_insert_classified db row =
  p15_insert_classified db session_part_table
    (session_part_cells row) (session_part_same_pk row)
    "session_part.message_id, session_part.ordinal"

let session_part_insert db row =
  Result.map_error classified_error_to_string
    (session_part_insert_classified db row)

(* Insert without the duplicate scan; caller has pre-validated
   PK uniqueness and the row bound (append/save rewrite).
   The twin still materializes the table first, so corrupt /
   unreadable segments refuse instead of blind-appending. *)
let session_part_insert_unchecked_classified db row =
  match check_cells_classified (session_part_cells row) with
  | Error _ as e -> e
  | Ok () -> (
      match materialize_table_classified db session_part_table with
      | Error _ as e -> e
      | Ok () ->
          insert_classified db session_part_table
            (session_part_cells row))

let session_part_insert_unchecked db row =
  match check_cells (session_part_cells row) with
  | Error _ as e -> e
  | Ok () -> insert db session_part_table (session_part_cells row)

(* INSERT OR REPLACE by PK; over-bound data keeps the old row *)
let session_part_put_classified db row =
  p15_put_classified db session_part_table (session_part_cells row)
    (session_part_same_pk row)

let session_part_put db row =
  Result.map_error classified_error_to_string
    (session_part_put_classified db row)

let session_part_delete_classified db message_id ordinal =
  p15_delete_classified db session_part_table (function
    | Text m :: _ :: Int o :: _ ->
        m = message_id && Int64.to_int o = ordinal
    | _ -> false)

let session_part_delete db message_id ordinal =
  Result.map_error classified_error_to_string
    (session_part_delete_classified db message_id ordinal)

(* FK CASCADE compensation: message delete *)
let session_part_delete_message_classified db message_id =
  delete_where_classified db session_part_table (function
    | Text m :: _ -> m = message_id | _ -> false)

let session_part_delete_message db message_id =
  Result.map_error classified_error_to_string
    (session_part_delete_message_classified db message_id)

(* FK CASCADE compensation: session delete *)
let session_part_delete_session_classified db session_id =
  delete_where_classified db session_part_table (function
    | _ :: Text s :: _ -> s = session_id | _ -> false)

let session_part_delete_session db session_id =
  Result.map_error classified_error_to_string
    (session_part_delete_session_classified db session_id)

(* update_message shape: replace every part row of one message.
   All rows are validated (cells, duplicate ordinals, row
   bound) before the old rows are touched, so a rejected
   replace keeps the old rows whole. *)
let session_part_replace_message db ~message_id rows =
  let rec validate seen = function
    | [] -> Ok ()
    | row :: rest ->
        if row.sp_message_id <> message_id then
          Error "session_part row message_id mismatch"
        else if List.mem row.sp_ordinal seen then
          Error
            "UNIQUE constraint failed: session_part.message_id, \
             session_part.ordinal"
        else (
          (* FK parents are checked here, before the old rows
             are deleted, so a rejected replace keeps them *)
          match
            Result.bind
              (check_cells (session_part_cells row))
              (fun () ->
                fk_check_row db session_part_table
                  session_part_columns (session_part_cells row))
          with
          | Error _ as e -> e
          | Ok () -> validate (row.sp_ordinal :: seen) rest)
  in
  match validate [] rows with
  | Error _ as e -> e
  | Ok () -> (
      match find_table db session_part_table with
      | None -> Error ("no such table: " ^ session_part_table)
      | Some t ->
          let old =
            List.length (session_part_list_message db message_id)
          in
          if t.row_count - old + List.length rows > max_rows then
            Error ("over " ^ string_of_int max_rows ^ " rows")
          else
            let ( let* ) = Result.bind in
            let* _ = session_part_delete_message db message_id in
            List.fold_left
              (fun acc row ->
                Result.bind acc (fun () ->
                    session_part_insert_unchecked db row))
              (Ok ()) rows)

(* Classified twin of the replace above: same validation
   order (mismatch / duplicate ordinal / cell bound / FK,
   all [Other_error] except a corrupt/io parent read), but
   the old-row count comes from the classified list getter
   and the delete/reinsert steps are the classified forms,
   so a corrupt or unreadable segment refuses before any
   row is touched.  The plain form keeps its historical
   swallowing count. *)
let session_part_replace_message_classified db ~message_id rows =
  let rec validate seen = function
    | [] -> Ok ()
    | row :: rest ->
        if row.sp_message_id <> message_id then
          Error
            (classified Other_error
               "session_part row message_id mismatch")
        else if List.mem row.sp_ordinal seen then
          Error
            (classified Other_error
               "UNIQUE constraint failed: session_part.message_id, \
                session_part.ordinal")
        else (
          match
            Result.bind
              (check_cells_classified (session_part_cells row))
              (fun () ->
                fk_check_row_classified db session_part_table
                  session_part_columns (session_part_cells row))
          with
          | Error _ as e -> e
          | Ok () -> validate (row.sp_ordinal :: seen) rest)
  in
  match validate [] rows with
  | Error _ as e -> e
  | Ok () -> (
      match find_table db session_part_table with
      | None ->
          Error
            (classified Other_error
               ("no such table: " ^ session_part_table))
      | Some t -> (
          match session_part_list_message_classified db message_id with
          | Error _ as e -> e
          | Ok old_rows ->
              if
                t.row_count - List.length old_rows + List.length rows
                > max_rows
              then
                Error
                  (classified Other_error
                     ("over " ^ string_of_int max_rows ^ " rows"))
              else
                let ( let* ) = Result.bind in
                let* _ =
                  session_part_delete_message_classified db message_id
                in
                List.fold_left
                  (fun acc row ->
                    Result.bind acc (fun () ->
                        session_part_insert_unchecked_classified db
                          row))
                  (Ok ()) rows))

(* ---- credential / env_secret semantics (phase 19) ----

   The last two of the 33 schema tables.  credential (9 cols):
   value is the JSON token text; active is 0/1/NULL (legacy
   rows may carry NULL integration_id / active and are skipped
   on read by the caller, exactly like sqlite).  env_secret
   (8 cols): unique (scope_key, name), FK project_id -> project
   ON DELETE CASCADE enforced at the raw row layer since
   phase 24.  Both value cells are unbounded text in sqlite
   and bounded by the 1MiB duck cell bound here: over-bound
   puts error honestly and keep the old row, never truncate
   (a dropped secret would be silent credential loss). *)

let credential_table = "credential"

let credential_columns =
  [ "id"; "integration_id"; "label"; "value"; "connector_id";
    "method_id"; "active"; "time_created"; "time_updated" ]

let credential_init db = p15_init db credential_table credential_columns

type credential_row = {
  cr_id : string;
  cr_integration_id : string option;
  cr_label : string;
  cr_value : string;
  cr_connector_id : string option;
  cr_method_id : string option;
  cr_active : int64 option;
  cr_created : int64;
  cr_updated : int64;
}

let credential_cells r =
  [ Text r.cr_id; p15_opt r.cr_integration_id; Text r.cr_label;
    Text r.cr_value; p15_opt r.cr_connector_id;
    p15_opt r.cr_method_id; p15_opti r.cr_active; Int r.cr_created;
    Int r.cr_updated ]

let credential_row_of_cells = function
  | [ Text id; integration_id; Text label; Text value; connector_id;
      method_id; active; Int created; Int updated ] ->
      Some
        { cr_id = id; cr_integration_id = p15_unopt integration_id;
          cr_label = label; cr_value = value;
          cr_connector_id = p15_unopt connector_id;
          cr_method_id = p15_unopt method_id;
          cr_active = p15_unopti active; cr_created = created;
          cr_updated = updated }
  | _ -> None

let credential_all_classified db =
  p15_all_classified db credential_table credential_row_of_cells

let credential_all db =
  match credential_all_classified db with
  | Ok rows -> rows
  | Error _ -> []

let credential_get_classified db id =
  keyed_first_classified db credential_table "id" (Text id)
    (fun cells ->
      match credential_row_of_cells cells with
      | Some r when r.cr_id = id -> Some r
      | _ -> None)
    (fun () ->
      Result.map
        (List.find_opt (fun r -> r.cr_id = id))
        (credential_all_classified db))

let credential_get db id =
  match credential_get_classified db id with
  | Ok v -> v
  | Error _ -> None

(* INSERT OR REPLACE by id, preserving row position. *)
(* phase 42: rows of one integration through the gated
   keyed path (domain credential list/active), insertion
   order; scan fallback as the other getters *)
let credential_list_integration_classified db integration_id =
  keyed_list_classified db credential_table "integration_id"
    (Text integration_id) credential_row_of_cells
    (fun () ->
      Result.map
        (List.filter
           (fun r -> r.cr_integration_id = Some integration_id))
        (credential_all_classified db))

let credential_list_integration db integration_id =
  match credential_list_integration_classified db integration_id with
  | Ok rows -> rows
  | Error _ -> []

let credential_put_classified db row =
  p15_put_classified db credential_table (credential_cells row)
    (fun cells ->
      match credential_row_of_cells cells with
      | Some r -> r.cr_id = row.cr_id
      | None -> false)

let credential_put db row =
  Result.map_error classified_error_to_string
    (credential_put_classified db row)

let credential_delete_classified db id =
  p15_delete_classified db credential_table (fun cells ->
      match credential_row_of_cells cells with
      | Some r -> r.cr_id = id
      | None -> false)

let credential_delete db id =
  Result.map_error classified_error_to_string
    (credential_delete_classified db id)

let env_secret_table = "env_secret"

let env_secret_columns =
  [ "id"; "name"; "scope"; "scope_key"; "project_id"; "value";
    "time_created"; "time_updated" ]

let env_secret_init db = p15_init db env_secret_table env_secret_columns

type env_secret_row = {
  es_id : string;
  es_name : string;
  es_scope : string;
  es_scope_key : string;
  es_project_id : string option;
  es_value : string;
  es_created : int64;
  es_updated : int64;
}

let env_secret_cells r =
  [ Text r.es_id; Text r.es_name; Text r.es_scope;
    Text r.es_scope_key; p15_opt r.es_project_id; Text r.es_value;
    Int r.es_created; Int r.es_updated ]

let env_secret_row_of_cells = function
  | [ Text id; Text name; Text scope; Text scope_key; project_id;
      Text value; Int created; Int updated ] ->
      Some
        { es_id = id; es_name = name; es_scope = scope;
          es_scope_key = scope_key;
          es_project_id = p15_unopt project_id; es_value = value;
          es_created = created; es_updated = updated }
  | _ -> None

let env_secret_all_classified db =
  p15_all_classified db env_secret_table env_secret_row_of_cells

let env_secret_all db =
  match env_secret_all_classified db with
  | Ok rows -> rows
  | Error _ -> []

let env_secret_get_key_classified db scope_key name =
  keyed_first_classified db env_secret_table "scope_key"
    (Text scope_key)
    (fun cells ->
      match env_secret_row_of_cells cells with
      | Some r
        when r.es_scope_key = scope_key && r.es_name = name ->
          Some r
      | _ -> None)
    (fun () ->
      Result.map
        (List.find_opt
           (fun r ->
             r.es_scope_key = scope_key && r.es_name = name))
        (env_secret_all_classified db))

let env_secret_get_key db scope_key name =
  match env_secret_get_key_classified db scope_key name with
  | Ok v -> v
  | Error _ -> None

(* Replace by the unique (scope_key, name) key, preserving row
   position; a row with the same id under another key is also
   replaced (sqlite PK conflict would error; the dispatch
   layer pre-checks and reports instead). *)
let env_secret_put_classified db row =
  p15_put_classified db env_secret_table (env_secret_cells row)
    (fun cells ->
      match env_secret_row_of_cells cells with
      | Some r ->
          (r.es_scope_key = row.es_scope_key && r.es_name = row.es_name)
          || r.es_id = row.es_id
      | None -> false)

let env_secret_put db row =
  Result.map_error classified_error_to_string
    (env_secret_put_classified db row)

let env_secret_delete_classified db scope_key name =
  p15_delete_classified db env_secret_table (fun cells ->
      match env_secret_row_of_cells cells with
      | Some r -> r.es_scope_key = scope_key && r.es_name = name
      | None -> false)

let env_secret_delete db scope_key name =
  Result.map_error classified_error_to_string
    (env_secret_delete_classified db scope_key name)

(* FK CASCADE compensation: deleting a project drops its
   project-scoped secret rows when the caller asks. *)
let env_secret_delete_project_classified db project_id =
  p15_delete_classified db env_secret_table (fun cells ->
      match env_secret_row_of_cells cells with
      | Some r -> r.es_project_id = Some project_id
      | None -> false)

let env_secret_delete_project db project_id =
  Result.map_error classified_error_to_string
    (env_secret_delete_project_classified db project_id)

(* FK parent-row checks (phase 20), kept as dispatch-layer
   early errors inside the shared duck lock.  Since phase 24
   the raw row layer enforces the same checks (see
   [fk_registry] above), so these are belt-and-braces: same
   message, raised before the write is attempted. *)
let fk_project db table id =
  if project_get db id <> None then Ok ()
  else fk_error table "project_id" "project"

let fk_session db table id =
  if session_v2_exists db id then Ok ()
  else fk_error table "session_id" "session_v2"

let fk_message db table id =
  if session_message_get db id <> None then Ok ()
  else fk_error table "message_id" "session_message"

let fk_blob db table hash =
  if blob_get db hash <> None then Ok ()
  else fk_error table "hash" "blob"

let fk_blob_v2 db table id =
  if blob_v2_get db id <> None then Ok ()
  else fk_error table "blob_id" "blob_v2"

let fk_event_sequence db aggregate_id =
  if event_sequence_get db aggregate_id <> None then Ok ()
  else fk_error "event" "aggregate_id" "event_sequence"

let fk_account db id =
  if account_get db id <> None then Ok ()
  else fk_error "account_state" "active_account_id" "account"

(* Generic table shape for the phase-19 legacy import: column
   list of an existing table, and a checked bulk insert that
   validates every row (width, cell bound, row bound) before
   inserting any, so a failed import leaves no partial rows. *)
let table_columns db name =
  match find_table db name with
  | None -> None
  | Some t -> Some t.columns

(* Phase 30: table names in creation order (SQL dump
   export in Sqlite_file). *)
let table_names db = List.map (fun t -> t.name) db.tables

let table_row_count db name =
  match find_table db name with None -> 0 | Some t -> t.row_count

let import_rows db name rows =
  match find_table db name with
  | None -> Error ("no such table: " ^ name)
  | Some t ->
      if t.row_count + List.length rows > max_rows then
        Error
          ("import over " ^ string_of_int max_rows ^ " rows: " ^ name)
      else
        let rec validate = function
          | [] -> Ok ()
          | cells :: rest ->
              if List.length cells <> List.length t.columns then
                Error ("import column count mismatch: " ^ name)
              else
                Result.bind (check_cells cells) (fun () -> validate rest)
        in
        Result.bind (validate rows) (fun () ->
            (* phase 24: bulk import is the FK-suspension path;
               the stock import walks tables child-before-parent,
               so parent rows may not exist yet (see
               [with_fk_suspended]) *)
            with_fk_suspended db (fun () ->
                List.fold_left
                  (fun acc cells ->
                    Result.bind acc (fun () -> insert db name cells))
                  (Ok ()) rows))

(* ---- persistence: DUCKDB2 append-only log (phase 7) ----

   Layout: magic "DUCKDB2\n", then framed records.  Frame:
   u32be payload length + payload + 16-byte MD5(payload).
   Payloads: 'S' snapshot (u32be table count; per table name,
   columns, rows in insertion order; cells tag 0 null / 1 int64be
   / 2 text), 'C' create table, 'I' insert row, 'D' delete one
   row (by full content, first match), 'R' replace one row.
   The first record must be a snapshot; later records replay in
   order.  [save] appends the journaled ops since load/last save
   (one write + fsync), so a one-row append on a full table
   writes ~100 bytes, not the whole file.  Crash recovery: a
   torn tail frame (incomplete length/payload/checksum, e.g.
   crash mid-append) is ignored on load and truncated on next
   Phase 21 adds a schema-version header: the first frame is
   'H' + u32be schema version, then the snapshot.  Pre-phase-21
   DUCKDB2 files (snapshot first, no header) and DUCKDB1 files
   load as schema version 0 and are migrated on [load] (see
   [migrate_file] below).  A header version above
   [current_schema_version] is rejected explicitly, never
   misread; pre-phase-21 code likewise rejects header files
   (first record is not a snapshot), so a newer file opened by
   older code fails honestly instead of being silently
   downgraded.  Crash recovery: a torn tail frame (incomplete
   length/payload/checksum, e.g. crash mid-append) is ignored
   on load and truncated on next save; a complete frame with a
   bad checksum, an absurd length, or a semantically
   impossible op (unknown table,
   duplicate create, missing delete/replace row, bound breach)
   is corruption and the whole load fails honestly.  When the
   log since the snapshot outgrows the snapshot (and 64 KiB),
   [save] compacts: atomic snapshot rewrite (temp file, fsync,
   rename, 0600) as before.  Legacy DUCKDB1 (whole-file +
   MD5 trailer) still loads; its first [save] migrates it to
   DUCKDB2.  Note the v1 writer stored rows newest-first, so v1
   load keeps file order as the internal newest-first list,
   restoring true insertion order (phase 6 flipped it on every
   save/load cycle). *)

let magic = "DUCKDB2\n"
let magic_v1 = "DUCKDB1\n"
let magic_v3 = "DUCKDB3\n"
let magic_v4 = "DUCKDB4\n"
let magic_v5 = "DUCKDB5\n"
let magic_v6 = "DUCKDB6\n"
let magic_v7 = "DUCKDB7\n"
(* Phase 38: segment payload chunk size for the shared
   row-integrity checksums in the DUCKDB6 directory.
   Phase 39: DUCKDB7 writes 256-byte sub-chunks (a packed
   miss reads/hashes an eighth of the bytes); DUCKDB6
   files keep verifying at 2048. *)
let seg_chunk_bytes_v6 = 2048
let seg_chunk_bytes = 256
let chunk_bytes_of_format format =
  if format >= 7 then seg_chunk_bytes else seg_chunk_bytes_v6
(* Phase 38: a table whose average serialized row is at
   most this gets packed ('P') index segments + chunk
   checksums; larger rows keep per-entry checksums. *)
let packed_max_avg_row = 1024
let max_record_bytes = 256 * 1024 * 1024
(* Phase 25 segment shape: at most 1024 rows and ~4 MiB of
   payload per segment frame (a single row may exceed the
   byte cap: 40 columns x 1 MiB cells). *)
let segment_max_rows = 1024
let segment_max_bytes = 4 * 1024 * 1024

let put_u32 buf n = Buffer.add_int32_be buf (Int32.of_int n)

(* phase 33: 'V' block entry-offset table *)
let put_u16 buf n = Buffer.add_uint16_be buf n

let put_str buf s =
  put_u32 buf (String.length s);
  Buffer.add_string buf s

let put_u64 buf n = Buffer.add_int64_be buf (Int64.of_int n)

let put_cell buf = function
  | Null -> Buffer.add_char buf '\000'
  | Int i ->
      Buffer.add_char buf '\001';
      Buffer.add_int64_be buf i
  | Text s ->
      Buffer.add_char buf '\002';
      put_str buf s

let put_row buf row = List.iter (put_cell buf) row

let header_payload db =
  let buf = Buffer.create 5 in
  Buffer.add_char buf 'H';
  put_u32 buf db.schema_version;
  Buffer.contents buf

(* ---- DUCKDB3 segmented snapshot (phase 25, index
   segments phase 28) ----

   Layout: magic "DUCKDB3\n", 'H' header frame (schema
   version, as phase 21), 'G' directory frame, then per-table
   'T' segment frames, then per-index index frames; the
   journal frames (C/I/D/R/K) append after the snapshot
   region exactly as in DUCKDB2.  Directory payload:
   'G', u64be snapshot_end (offset where journal begins),
   u32be table count; per table name, columns, u32be row
   count, u32be segment count, per segment u64be frame
   offset + u32be payload length + u32be row count; u32be
   index count; per index table, column, u64be frame offset,
   u32be payload length.  Segment payload: 'T', u32be row
   count, per row u32be row length + row bytes (cells as
   before), rows in insertion order.

   Index payload, phase 28 ('Y', sorted): 'Y', table,
   column, u32be entry count, u32be entries per block,
   u32be block count, u32be block-directory length, 16-byte
   MD5 of (header prefix ^ block directory), then the block
   directory, then the blocks.  Directory entry per block:
   first key cell, last key cell, u32be payload-relative
   block offset, u32be block length, 16-byte MD5 of the
   block bytes.  Block: u32be entry count, that many u32be
   entry offsets (block-relative), then entries sorted by
   (key, insertion seq): key cell, u64be absolute row
   offset, u32be row length, 4-byte MD5 prefix of the row
   bytes, u32be insertion seq.  A probe verifies the
   directory MD5 once, then only the MD5 of block(s) it
   touches; corruption in an untouched block surfaces when
   that block is first probed (or on full cache build,
   which verifies the whole frame as before).  Phase-25
   'X' payloads (entries in insertion order, no blocks)
   are still read by the full-parse path; new snapshots
   never write them.

   Index payload, phase 29 ('Z', covering sorted): like
   'Y' with three changes.  The header carries one extra
   u32be after the directory length: the metadata column
   count (table columns - 1).  Directory entries store an
   8-byte FNV-1a 64 block checksum instead of the 16-byte
   MD5.  Entries store an 8-byte FNV-1a 64 row checksum
   instead of the 4-byte MD5 prefix, and after the seq a
   metadata cell per non-key column in column order:
   tag byte 0 = Null, 1 = Int (zigzag varint value),
   2 = Text (uvarint byte length).  A probe verifies the
   directory MD5 once, then the FNV checksum of each
   block it touches, in full, before searching it; a
   metadata answer is read out of the verified block and
   never touches row bytes, while a full-row answer
   additionally verifies the row FNV over the fetched
   bytes.  Corruption semantics match phase 28 (touched
   data verified and reported, untouched blocks surface
   on first touch); only the checksum cost drops.
   Phase-28 'Y' payloads still load through the probe and
   full-parse paths; new snapshots write 'Z' only, and
   older code reading 'Z' reports bad index record type.
   Index payload, phase 32 ('W'): 'Z' layout with the
   four-lane FNV-1a 64 for block and row checksums.
   Phase 33 ('V', slim covering): 'W' header and directory,
   but the block entry-offset table is u16be per entry and
   each entry is key cell, u32be absolute row offset,
   uvarint row length, 8-byte lane row checksum, metadata
   cells (no insertion seq: equal keys are already in
   insertion order by entry position).  Written only when
   every row offset fits u32 and every block fits u16
   offsets; otherwise 'W' is written exactly as phase 32.
   'W'/'Z'/'Y'/'X' payloads still load through the probe
   and full-parse paths; older code reading 'V' reports
   bad index record type.
   All offsets are fixed-width, so the directory size is
   known before the offsets are: the plan builds segment
   and index payloads, measures the directory with dummy
   offsets, then lays out frames and rebuilds it for real.
   Phase 28 streams the plan to the temp file frame by
   frame; no whole-file string is assembled. *)

(* Total order on key cells for sorted index segments:
   Null < Int < Text; [compare_cell a b = 0] iff [a = b]. *)
let compare_cell a b =
  match a with
  | Null -> (match b with Null -> 0 | _ -> -1)
  | Int x -> (
      match b with
      | Null -> 1
      | Int y -> Int64.compare x y
      | Text _ -> -1)
  | Text x -> (
      match b with
      | Null | Int _ -> 1
      | Text y -> String.compare x y)

(* Phase 32 monotone estimate value of a key cell for
   interpolation search inside an index block: Int keys
   by value, Text keys by their first six bytes as a
   big-endian fraction (monotone in lexicographic order
   up to the sixth byte).  Only ever a search hint; the
   probe verifies by comparison, so an imprecise value
   costs steps, never correctness. *)
(* Phase 41: float accumulator as a recursion argument
   (unboxed) instead of a float ref (boxed per update);
   the probe calls this once per key. *)
let rec key_estimate_go str n i acc =
  if i < n then
    key_estimate_go str n (i + 1)
      ((acc *. 256.0) +. float_of_int (Char.code str.[i]))
  else if i < 6 then key_estimate_go str n (i + 1) (acc *. 256.0)
  else acc

let key_estimate_value = function
  | Null -> 0.0
  | Int i -> Int64.to_float i
  | Text str ->
      key_estimate_go str (min 6 (String.length str)) 0 0.0

(* Serialized size of one cell (put_cell shape). *)
let cell_size = function
  | Null -> 1
  | Int _ -> 9
  | Text s -> 5 + String.length s

let index_block_entries = 512

(* FNV-1a 64, word-at-a-time: the phase-29 block/row
   checksum.  Every input byte feeds the state (the tail
   byte-wise), a single changed word always changes the
   result (xor difference times an odd prime power), and
   the stored 8-byte value detects accidental corruption
   with probability 1 - 2^-64 -- stronger than the 4-byte
   MD5 prefix it replaces, at ~10x the throughput.  It is
   a corruption check, not a MAC: like the MD5 prefix,
   it does not resist deliberate forgery. *)
let fnv1a64_sub (s : string) (pos : int) (len : int) : int64 =
  let stop = pos + len in
  let h = ref 0xcbf29ce484222325L in
  let i = ref pos in
  (* phase 32: four words per iteration, same values *)
  while !i + 32 <= stop do
    let j = !i in
    h :=
      Int64.mul
        (Int64.logxor !h (String.get_int64_le s j))
        0x100000001b3L;
    h :=
      Int64.mul
        (Int64.logxor !h (String.get_int64_le s (j + 8)))
        0x100000001b3L;
    h :=
      Int64.mul
        (Int64.logxor !h (String.get_int64_le s (j + 16)))
        0x100000001b3L;
    h :=
      Int64.mul
        (Int64.logxor !h (String.get_int64_le s (j + 24)))
        0x100000001b3L;
    i := j + 32
  done;
  while !i + 8 <= stop do
    h :=
      Int64.mul
        (Int64.logxor !h (String.get_int64_le s !i))
        0x100000001b3L;
    i := !i + 8
  done;
  while !i < stop do
    h :=
      Int64.mul
        (Int64.logxor !h (Int64.of_int (Char.code s.[!i])))
        0x100000001b3L;
    incr i
  done;
  Int64.logxor !h (Int64.of_int len)

let fnv1a64 (s : string) : int64 =
  fnv1a64_sub s 0 (String.length s)

let fnv1a64_bytes s =
  let v = fnv1a64 s in
  String.init 8 (fun i ->
      Char.chr
        (Int64.to_int
           (Int64.logand
              (Int64.shift_right_logical v (56 - (8 * i)))
              0xffL)))

(* Phase 32 four-lane FNV-1a 64: lanes run over strided
   8-byte words (tail words/bytes into lane 0), each lane
   the same xor-multiply recurrence with its own seed,
   combined by xor-multiply steps (injective in each
   lane: xor with a constant, multiply by an odd prime).
   Every input byte feeds exactly one lane, a single
   changed word always changes the result, and accidental
   corruption is detected with probability 1 - 2^-64,
   exactly the 'Z' FNV guarantee -- at twice the
   throughput, because the four multiply chains are
   independent.  Like FNV it is a corruption check, not
   a MAC. *)
let lane64_sub (s : string) (pos : int) (len : int) : int64 =
  let prime = 0x100000001b3L in
  let stop = pos + len in
  let h0 = ref 0xcbf29ce484222325L in
  let h1 = ref 0x9e3779b97f4a7c15L in
  let h2 = ref 0xc2b2ae3d27d4eb4fL in
  let h3 = ref 0x165667b19e3779f9L in
  let i = ref pos in
  while !i + 32 <= stop do
    let j = !i in
    h0 :=
      Int64.mul (Int64.logxor !h0 (String.get_int64_le s j)) prime;
    h1 :=
      Int64.mul
        (Int64.logxor !h1 (String.get_int64_le s (j + 8)))
        prime;
    h2 :=
      Int64.mul
        (Int64.logxor !h2 (String.get_int64_le s (j + 16)))
        prime;
    h3 :=
      Int64.mul
        (Int64.logxor !h3 (String.get_int64_le s (j + 24)))
        prime;
    i := j + 32
  done;
  while !i + 8 <= stop do
    h0 :=
      Int64.mul (Int64.logxor !h0 (String.get_int64_le s !i)) prime;
    i := !i + 8
  done;
  while !i < stop do
    h0 :=
      Int64.mul
        (Int64.logxor !h0 (Int64.of_int (Char.code s.[!i])))
        prime;
    incr i
  done;
  let h = Int64.mul (Int64.logxor !h0 !h1) prime in
  let h = Int64.mul (Int64.logxor h !h2) prime in
  let h = Int64.mul (Int64.logxor h !h3) prime in
  Int64.logxor h (Int64.of_int len)

let lane64_bytes s =
  let v = lane64_sub s 0 (String.length s) in
  String.init 8 (fun i ->
      Char.chr
        (Int64.to_int
           (Int64.logand
              (Int64.shift_right_logical v (56 - (8 * i)))
              0xffL)))

(* Phase 146: incremental lane64 over pieces fed in
   order, for payloads emitted piecewise instead of
   materialized whole (the directory).  The total
   length is known up front, which pins the lane
   assignment exactly as [lane64_sub]: 8-byte words
   inside the leading whole 32-byte blocks go to the
   lane of their strided position, the remaining
   tail words and bytes all go to lane 0.  Feeding
   any split of the same bytes yields the same value
   as [lane64_sub] over the whole string. *)
type lane64_stream = {
  ls_len : int;
  mutable ls_pos : int;
  mutable ls_h0 : int64;
  mutable ls_h1 : int64;
  mutable ls_h2 : int64;
  mutable ls_h3 : int64;
  ls_pending : Bytes.t;
  mutable ls_pending_len : int;
}

let lane64_stream_create len =
  { ls_len = len;
    ls_pos = 0;
    ls_h0 = 0xcbf29ce484222325L;
    ls_h1 = 0x9e3779b97f4a7c15L;
    ls_h2 = 0xc2b2ae3d27d4eb4fL;
    ls_h3 = 0x165667b19e3779f9L;
    ls_pending = Bytes.create 8;
    ls_pending_len = 0 }

(* The feed loop keeps the four lanes in local refs
   and inlines the word step in the loop body,
   mirroring [lane64_sub]: routing each word through
   a closure or the record fields boxed every int64
   intermediate and allocated more than the payload
   materialization this phase removes (measured on
   the phase-146 fixture: 1,003,000 bytes allocated
   by a no-op compaction vs 509,672 before).  Lanes
   are stored back once per feed. *)
let lane64_stream_feed st s off len =
  let prime = 0x100000001b3L in
  let h0 = ref st.ls_h0 in
  let h1 = ref st.ls_h1 in
  let h2 = ref st.ls_h2 in
  let h3 = ref st.ls_h3 in
  let full_end = st.ls_len - (st.ls_len mod 32) in
  let stop = off + len in
  let i = ref off in
  if st.ls_pending_len > 0 then begin
    let take = min (8 - st.ls_pending_len) len in
    Bytes.blit_string s off st.ls_pending st.ls_pending_len take;
    st.ls_pending_len <- st.ls_pending_len + take;
    st.ls_pos <- st.ls_pos + take;
    i := off + take;
    if st.ls_pending_len = 8 then begin
      let word_start = st.ls_pos - 8 in
      let w = Bytes.get_int64_le st.ls_pending 0 in
      if word_start < full_end then
        match (word_start / 8) mod 4 with
        | 0 -> h0 := Int64.mul (Int64.logxor !h0 w) prime
        | 1 -> h1 := Int64.mul (Int64.logxor !h1 w) prime
        | 2 -> h2 := Int64.mul (Int64.logxor !h2 w) prime
        | _ -> h3 := Int64.mul (Int64.logxor !h3 w) prime
      else h0 := Int64.mul (Int64.logxor !h0 w) prime;
      st.ls_pending_len <- 0
    end
  end;
  while stop - !i >= 8 do
    let w = String.get_int64_le s !i in
    if st.ls_pos < full_end then
      match (st.ls_pos / 8) mod 4 with
      | 0 -> h0 := Int64.mul (Int64.logxor !h0 w) prime
      | 1 -> h1 := Int64.mul (Int64.logxor !h1 w) prime
      | 2 -> h2 := Int64.mul (Int64.logxor !h2 w) prime
      | _ -> h3 := Int64.mul (Int64.logxor !h3 w) prime
    else h0 := Int64.mul (Int64.logxor !h0 w) prime;
    st.ls_pos <- st.ls_pos + 8;
    i := !i + 8
  done;
  if !i < stop then begin
    Bytes.blit_string s !i st.ls_pending 0 (stop - !i);
    st.ls_pending_len <- stop - !i;
    st.ls_pos <- st.ls_pos + (stop - !i)
  end;
  st.ls_h0 <- !h0;
  st.ls_h1 <- !h1;
  st.ls_h2 <- !h2;
  st.ls_h3 <- !h3

let lane64_stream_finish st =
  assert (st.ls_pos = st.ls_len);
  let prime = 0x100000001b3L in
  for k = 0 to st.ls_pending_len - 1 do
    st.ls_h0 <-
      Int64.mul
        (Int64.logxor st.ls_h0
           (Int64.of_int (Char.code (Bytes.get st.ls_pending k))))
        prime
  done;
  let h = Int64.mul (Int64.logxor st.ls_h0 st.ls_h1) prime in
  let h = Int64.mul (Int64.logxor h st.ls_h2) prime in
  let h = Int64.mul (Int64.logxor h st.ls_h3) prime in
  let v = Int64.logxor h (Int64.of_int st.ls_len) in
  String.init 8 (fun i ->
      Char.chr
        (Int64.to_int
           (Int64.logand
              (Int64.shift_right_logical v (56 - (8 * i)))
              0xffL)))

(* Phase 34: lane checksum over a [Bytes] subrange (segment
   building checksums rows in place) and the DUCKDB4 frame:
   u32be length + payload + 8-byte lane64(payload). *)
let lane64_sub_bytes (s : bytes) (pos : int) (len : int) : int64 =
  lane64_sub (Bytes.unsafe_to_string s) pos len

let frame_trailer_len format = if format >= 4 then 8 else 16

let frame payload =
  let buf = Buffer.create (String.length payload + 12) in
  put_u32 buf (String.length payload);
  Buffer.add_string buf payload;
  Buffer.add_string buf (lane64_bytes payload);
  Buffer.contents buf

(* Unsigned LEB128 varint of a non-negative int64, and
   zigzag for signed values: covering-index metadata
   stays 1-3 bytes for the common small int / short text
   length instead of a fixed 9/5. *)
let put_uvarint buf (v : int64) =
  let rec go v =
    let low = Int64.to_int (Int64.logand v 0x7fL) in
    let rest = Int64.shift_right_logical v 7 in
    if rest = 0L then Buffer.add_char buf (Char.chr low)
    else begin
      Buffer.add_char buf (Char.chr (low lor 0x80));
      go rest
    end
  in
  go v

let put_zigzag buf (v : int64) =
  put_uvarint buf
    (Int64.logxor (Int64.shift_left v 1)
       (Int64.shift_right v 63))

(* Phase 37 compact serial-type cell encoding ('S' row
   segments, 'U' index keys): tag 0 = Null; tags 1-8 =
   Int in that many signed big-endian bytes (minimal
   width); tag 9 = Text, uvarint byte length + bytes;
   tags 16-255 = Text with byte length tag-16 (0-239) +
   bytes.  Tags 10-15 are reserved and corrupt.  The
   metadata twin carries Int in full and Text by length
   only, same tag meanings (tag 9: uvarint length, no
   bytes).  A defgraph edge row drops 27 -> 14 bytes and
   its dst_id index entry 30 -> 23; checksum coverage is
   unchanged (lane64 over the compact row bytes, block
   lane64 over the block). *)
let int_byte_count v =
  let rec go n =
    if n >= 8 then 8
    else
      let bound = Int64.shift_left 1L (8 * n - 1) in
      if v >= Int64.neg bound && v < bound then n else go (n + 1)
  in
  go 1

let uvarint_len v =
  let rec go v n =
    if v < 128 then n else go (v lsr 7) (n + 1)
  in
  go v 1

let cell_compact_size = function
  | Null -> 1
  | Int i -> 1 + int_byte_count i
  | Text s ->
      let n = String.length s in
      if n <= 239 then 1 + n else 1 + uvarint_len n + n

let put_cell_compact buf = function
  | Null -> Buffer.add_char buf '\000'
  | Int i ->
      let n = int_byte_count i in
      Buffer.add_char buf (Char.chr n);
      for k = n - 1 downto 0 do
        Buffer.add_char buf
          (Char.chr
             (Int64.to_int
                (Int64.logand
                   (Int64.shift_right i (8 * k))
                   0xffL)))
      done
  | Text s ->
      let n = String.length s in
      if n <= 239 then begin
        Buffer.add_char buf (Char.chr (16 + n));
        Buffer.add_string buf s
      end
      else begin
        Buffer.add_char buf '\009';
        put_uvarint buf (Int64.of_int n);
        Buffer.add_string buf s
      end

let put_cell_meta_compact buf = function
  | Null -> Buffer.add_char buf '\000'
  | Int i ->
      let n = int_byte_count i in
      Buffer.add_char buf (Char.chr n);
      for k = n - 1 downto 0 do
        Buffer.add_char buf
          (Char.chr
             (Int64.to_int
                (Int64.logand
                   (Int64.shift_right i (8 * k))
                   0xffL)))
      done
  | Text s ->
      let n = String.length s in
      if n <= 239 then Buffer.add_char buf (Char.chr (16 + n))
      else begin
        Buffer.add_char buf '\009';
        put_uvarint buf (Int64.of_int n)
      end

(* Compact cell into exact-size segment bytes; returns the
   position just past it.  Mirrors [put_cell_compact]. *)
let write_cell_compact_bytes buf pos = function
  | Null ->
      Bytes.set buf pos '\000';
      pos + 1
  | Int i ->
      let n = int_byte_count i in
      Bytes.set buf pos (Char.chr n);
      for k = 0 to n - 1 do
        Bytes.set buf (pos + 1 + k)
          (Char.chr
             (Int64.to_int
                (Int64.logand
                   (Int64.shift_right i (8 * (n - 1 - k)))
                   0xffL)))
      done;
      pos + 1 + n
  | Text str ->
      let n = String.length str in
      if n <= 239 then begin
        Bytes.set buf pos (Char.chr (16 + n));
        Bytes.blit_string str 0 buf (pos + 1) n;
        pos + 1 + n
      end
      else begin
        Bytes.set buf pos '\009';
        let p = ref (pos + 1) in
        let v = ref n in
        while !v >= 128 do
          Bytes.set buf !p (Char.chr ((!v land 0x7f) lor 0x80));
          v := !v lsr 7;
          incr p
        done;
        Bytes.set buf !p (Char.chr !v);
        incr p;
        Bytes.blit_string str 0 buf !p n;
        !p + n
      end

let write_uvarint_bytes buf pos v =
  let p = ref pos in
  let v = ref v in
  while !v >= 128 do
    Bytes.set buf !p (Char.chr ((!v land 0x7f) lor 0x80));
    v := !v lsr 7;
    incr p
  done;
  Bytes.set buf !p (Char.chr !v);
  !p + 1

(* Phase 43: streaming snapshot save.  The plan measures
   every table (row sizes, segment grouping, packed /
   checksum decisions, directory length, segment offsets)
   without building any payload; [save_snapshot] then
   builds, writes and drops one segment payload at a
   time, then one index payload at a time, and writes
   the directory frame last into its reserved slot
   (seek back in the temp file -- a crash leaves only
   the temp, the original is untouched until rename).
   The bytes are identical to the phase-42 plan-then-
   write form: same segment/index/directory payloads in
   the same order.  Peak retained payload drops from
   the whole snapshot (~110MB on defgraph large, held
   alongside the live rows) to one segment (<= ~4MiB)
   or one index; spans are parallel arrays, and row
   checksums are one [Bytes] of 8 bytes per row instead
   of a tuple + 8-byte string per row.  Packed tables
   whose every index entry provably fits the u8 length
   table skip the per-row checksum entirely (the 'P'
   entries never carry it; the bound is conservative,
   so a table that might fall back to 'U' still computes
   checksums).  Index payloads for the 'P'/'U' modes are
   built exact-size in one [Bytes] (entry lengths first,
   then entries, block checksums and directory written
   in place) instead of per-block [Buffer]s copied into
   the payload; 'V'/'W' keep the buffer path. *)

let cell_meta_compact_size = function
  | Null -> 1
  | Int i -> 1 + int_byte_count i
  | Text s ->
      let n = String.length s in
      if n <= 239 then 1 else 1 + uvarint_len n

(* unsigned: a full-width zigzag delta can set the sign
   bit (packed block spanning Int64.min_int..max_int) *)
let uvarint_len64 v =
  let rec go v n =
    if Int64.unsigned_compare v 128L < 0 then n
    else go (Int64.shift_right_logical v 7) (n + 1)
  in
  go v 1

let zigzag_len64 v =
  uvarint_len64
    (Int64.logxor (Int64.shift_left v 1) (Int64.shift_right v 63))

let write_uvarint64_bytes buf pos v =
  let p = ref pos in
  let v = ref v in
  while Int64.unsigned_compare !v 128L >= 0 do
    Bytes.set buf !p
      (Char.chr (Int64.to_int (Int64.logand !v 0x7fL) lor 0x80));
    v := Int64.shift_right_logical !v 7;
    incr p
  done;
  Bytes.set buf !p (Char.chr (Int64.to_int !v));
  !p + 1

let write_zigzag_bytes buf pos v =
  write_uvarint64_bytes buf pos
    (Int64.logxor (Int64.shift_left v 1) (Int64.shift_right v 63))

let write_cell_meta_compact_bytes buf pos = function
  | Null ->
      Bytes.set buf pos '\000';
      pos + 1
  | Int i ->
      let n = int_byte_count i in
      Bytes.set buf pos (Char.chr n);
      for k = 0 to n - 1 do
        Bytes.set buf (pos + 1 + k)
          (Char.chr
             (Int64.to_int
                (Int64.logand
                   (Int64.shift_right i (8 * (n - 1 - k)))
                   0xffL)))
      done;
      pos + 1 + n
  | Text s ->
      let n = String.length s in
      if n <= 239 then begin
        Bytes.set buf pos (Char.chr (16 + n));
        pos + 1
      end
      else begin
        Bytes.set buf pos '\009';
        write_uvarint_bytes buf (pos + 1) n
      end

let write_cell_bytes buf pos = function
  | Null ->
      Bytes.set buf pos '\000';
      pos + 1
  | Int i ->
      Bytes.set buf pos '\001';
      Bytes.set_int64_be buf (pos + 1) i;
      pos + 9
  | Text str ->
      Bytes.set buf pos '\002';
      Bytes.set_int32_be buf (pos + 1)
        (Int32.of_int (String.length str));
      Bytes.blit_string str 0 buf (pos + 5) (String.length str);
      pos + 5 + String.length str

type table_plan = {
  tp_table : table;
  tp_rows : cell list array; (* insertion order *)
  tp_sizes : int array; (* compact row sizes *)
  tp_meta_totals : int array; (* compact metadata size, all cols *)
  (* (first row, row count, payload length) per segment *)
  tp_segments : (int * int * int) array;
  tp_seg_offsets : int array; (* absolute frame offsets *)
  tp_packed : bool;
  tp_need_checksum : bool;
  tp_indexed : bool;
  mutable tp_chunk_tables : string array;
  (* absolute row offsets / lengths / lane64 checksums
     (8 bytes per row, empty when not computed), filled
     as segments are written; indexed tables only *)
  tp_span_offsets : int array;
  tp_span_lens : int array;
  tp_span_checksums : Bytes.t;
  (* phase 136: [Some segments] when this table's segment
     frames are copied verbatim from the base snapshot at
     their old offsets (table untouched since that
     snapshot, never materialized); [tp_rows]/spans are
     then empty and the segment plan is the directory's *)
  tp_reuse : snap_segment array option;
  (* phase 142: base segment frames reused as a prefix
     of an append-only table (empty when none); the
     first [Array.length tp_prefix_reuse] entries of
     [tp_segments] are those frames at their old
     offsets, the rest are appended-row segments built
     fresh, and the table's indexes are rebuilt *)
  tp_prefix_reuse : snap_segment array;
  (* phase 144: rows before [tp_rows] that live only in
     the prefix segment frames.  Nonzero only for a
     still-lazy append-only table planned from its
     insert overlay alone: [tp_rows]/[tp_sizes]/
     [tp_meta_totals]/spans then cover just the
     appended rows (row [tp_base_rows + k] is entry
     [k]), while [tp_segments] first-row fields stay
     global.  0 for every materialized plan *)
  tp_base_rows : int;
}

(* Phase 142: per-table reuse decision for a preserving
   snapshot rewrite -- whole-table frame reuse (phase
   136), prefix segment reuse for an append-only table,
   or a whole rebuild. *)
type reuse_decision =
  | No_reuse
  | Full_reuse of snap_segment array
  | Prefix_reuse of snap_segment array

type snapshot_plan = {
  pl_tables : table_plan list;
  (* per index: declaration, table plan, key column, and
     phase 136 the base frame (offset, payload length) to
     copy verbatim when the table is reused *)
  pl_indexes :
    (key_index * table_plan * int * (int * int) option) list;
  pl_header_frame : string;
  pl_dir_len : int;
  pl_dir_offset : int; (* frame offset of the directory *)
  (* phase 138: sparse slack reserved after the
     directory frame on a contiguous write, so a later
     preserving rewrite can grow the directory into it;
     0 on the preserving layout (slack there is whatever
     head space the base file already has) *)
  pl_dir_slack : int;
  pl_segments_end : int; (* offset where index frames begin *)
  (* phase 136: frame bytes copied verbatim (reused
     segment + index frames, trailers included);
     phase 142 includes prefix segment frames of
     append-only tables *)
  pl_reused_bytes : int;
  (* phase 142: the prefix segment share of
     [pl_reused_bytes] *)
  pl_partial_reused_bytes : int;
}

(* [reuse t] decides per table whether its base-snapshot
   segment frames are copied verbatim (phase 136 whole
   table, phase 142 append-only prefix; the caller
   checks eligibility).  [preserve_from] is the append
   cursor for changed tables' segment frames in that
   layout (the old snapshot end); [None] is the
   historical contiguous layout right after the
   directory. *)
let snapshot_plan_gen db ~reuse ~preserve_from =
  let indexes =
    List.filter_map
      (fun ki ->
        match find_table db ki.ki_table with
        | Some t -> (
            match column_index t.columns ki.ki_column with
            | Some col -> Some (ki, t, col)
            | None -> None)
        | None -> None)
      db.indexes
  in
  let index_cols_of t =
    List.filter_map
      (fun (_, tt, col) -> if tt == t then Some col else None)
      indexes
  in
  (* phase 144: a still-lazy append-only table (insert-
     only overlay over its base segments) can plan from
     the overlay rows alone -- prefix frames carry,
     appended rows group as in phase 142, indexes merge
     as in phase 143 -- provided the canonical packed
     decision is pinned without the prefix row sizes
     and the segment count is within the fragmentation
     bound.  The packed decision compares the average
     compact row size against [packed_max_avg_row]; a
     prefix segment payload is 5 header bytes plus, per
     row, a 1-to-5-byte length varint and the row, so
     the prefix total lies in a narrow interval and the
     decision is pinned whenever the whole interval
     lands on one side and agrees with the base
     segments' chunk tables.  The fragmentation bound
     uses the row-cap lower bound on the canonical
     segment count; a table whose canonical grouping
     is byte-capped far past that bound simply does
     not qualify and materializes as before.  Returns
     the base segments, their row count and the packed
     decision; any doubt is [None] *)
  let lazy_append t =
    match reuse t with
    | Prefix_reuse base_segments -> (
        match t.snap with
        | Some st
          when t.rows = [] && Hashtbl.length t.ov_replaced = 0
               && t.ov_inserted <> []
               && st.st_segments == base_segments
               && Array.length base_segments > 0 ->
            let base_rows =
              Array.fold_left
                (fun acc seg -> acc + seg.seg_rows)
                0 base_segments
            in
            let appended = List.length t.ov_inserted in
            let n = base_rows + appended in
            let indexed = index_cols_of t <> [] in
            let packed_base = base_segments.(0).seg_chunks <> "" in
            let packed =
              if not indexed then
                if packed_base then None else Some false
              else begin
                let payload =
                  Array.fold_left
                    (fun acc seg -> acc + seg.seg_len)
                    0 base_segments
                in
                let header = 5 * Array.length base_segments in
                let appended_total =
                  List.fold_left
                    (fun acc row ->
                      acc
                      + List.fold_left
                          (fun a c -> a + cell_compact_size c)
                          0 row)
                    0 t.ov_inserted
                in
                let total_lb =
                  max 0 (payload - header - (5 * base_rows))
                  + appended_total
                in
                let total_ub =
                  payload - header - base_rows + appended_total
                in
                if total_ub / n <= packed_max_avg_row then
                  if packed_base then Some true else None
                else if total_lb / n > packed_max_avg_row then
                  if packed_base then None else Some false
                else None
              end
            in
            (match packed with
             | Some packed
               when base_rows > 0 && n = t.row_count
                    && Array.length base_segments
                       <= (n + segment_max_rows - 1)
                          / segment_max_rows
                          + 8 ->
                 Some (base_segments, base_rows, packed)
             | _ -> None)
        | _ -> None)
    | Full_reuse _ | No_reuse -> None
  in
  List.iter
    (fun t ->
      match reuse t with
      | Full_reuse _ -> ()
      | No_reuse | Prefix_reuse _ ->
          if lazy_append t = None then
            (* a prefix table materializes like any changed
               table: its indexes rebuild over all rows.
               Phase 144: a qualifying lazy append-only
               table is the exception; if one of its
               indexes cannot merge, the writer
               materializes it then *)
            match materialize_classified t with
            | Ok () -> ()
            | Error e -> raise (Classified_error e))
    db.tables;
  let plans =
    List.map
      (fun t ->
        match reuse t with
        | Full_reuse snap_segments ->
            let cols = index_cols_of t in
            let indexed = cols <> [] in
            let first = ref 0 in
            let segments =
              Array.map
                (fun seg ->
                  let entry = (!first, seg.seg_rows, seg.seg_len) in
                  first := !first + seg.seg_rows;
                  entry)
                snap_segments
            in
            { tp_table = t;
              tp_rows = [||];
              tp_sizes = [||];
              tp_meta_totals = [||];
              tp_segments = segments;
              tp_seg_offsets =
                Array.map (fun seg -> seg.seg_offset) snap_segments;
              (* packed iff the base directory carries chunk
                 tables (empty table: the historical
                 indexed decision, no chunk bytes either
                 way) *)
              tp_packed =
                if Array.length snap_segments = 0 then indexed
                else snap_segments.(0).seg_chunks <> "";
              tp_need_checksum = false;
              tp_indexed = indexed;
              tp_chunk_tables =
                Array.map (fun seg -> seg.seg_chunks) snap_segments;
              tp_span_offsets = [||];
              tp_span_lens = [||];
              tp_span_checksums = Bytes.empty;
              tp_reuse = Some snap_segments;
              tp_prefix_reuse = [||];
              tp_base_rows = 0 }
        | Prefix_reuse _ when lazy_append t <> None ->
            (* phase 144: plan from the insert overlay
               alone.  Appended rows group under the same
               caps as phase 142's appended grouping, so
               segment shapes, directory length and
               allocation match the materialized plan;
               only the prefix rows are absent.  Appended
               checksums are always recorded when indexed
               (the packed-guarantee scan needs the prefix
               rows), so an index merge -- or the
               materializing fallback -- has them *)
            let base_segments, base_rows, packed =
              match lazy_append t with
              | Some x -> x
              | None -> assert false
            in
            let rows = Array.of_list (List.rev t.ov_inserted) in
            let appended = Array.length rows in
            let sizes = Array.make appended 0 in
            let meta_totals = Array.make appended 0 in
            Array.iteri
              (fun i row ->
                let size = ref 0 in
                let meta = ref 0 in
                List.iter
                  (fun c ->
                    size := !size + cell_compact_size c;
                    meta := !meta + cell_meta_compact_size c)
                  row;
                sizes.(i) <- !size;
                meta_totals.(i) <- !meta)
              rows;
            let indexed = index_cols_of t <> [] in
            let appended_segments = ref [] in
            let start = ref 0 in
            let count = ref 0 in
            let len = ref 5 in
            for i = 0 to appended - 1 do
              let add = uvarint_len sizes.(i) + sizes.(i) in
              if
                !count > 0
                && (!count >= segment_max_rows
                    || !len + add > segment_max_bytes)
              then begin
                appended_segments :=
                  (base_rows + !start, !count, !len)
                  :: !appended_segments;
                start := i;
                count := 1;
                len := 5 + add
              end
              else begin
                incr count;
                len := !len + add
              end
            done;
            if !count > 0 then
              appended_segments :=
                (base_rows + !start, !count, !len)
                :: !appended_segments;
            let first = ref 0 in
            let prefix_segments =
              Array.map
                (fun seg ->
                  let entry = (!first, seg.seg_rows, seg.seg_len) in
                  first := !first + seg.seg_rows;
                  entry)
                base_segments
            in
            let segments =
              Array.append prefix_segments
                (Array.of_list (List.rev !appended_segments))
            in
            { tp_table = t;
              tp_rows = rows;
              tp_sizes = sizes;
              tp_meta_totals = meta_totals;
              tp_segments = segments;
              tp_seg_offsets =
                Array.init (Array.length segments) (fun si ->
                    if si < Array.length base_segments then
                      base_segments.(si).seg_offset
                    else 0);
              tp_packed = packed;
              tp_need_checksum = indexed;
              tp_indexed = indexed;
              tp_chunk_tables =
                Array.init (Array.length segments) (fun si ->
                    if si < Array.length base_segments then
                      base_segments.(si).seg_chunks
                    else "");
              tp_span_offsets =
                (if indexed then Array.make appended 0 else [||]);
              tp_span_lens =
                (if indexed then Array.copy sizes else [||]);
              tp_span_checksums =
                (if indexed then Bytes.create (8 * appended)
                 else Bytes.empty);
              tp_reuse = None;
              tp_prefix_reuse = base_segments;
              tp_base_rows = base_rows }
        | (No_reuse | Prefix_reuse _) as decision ->
        let n = List.length t.rows in
        let rows = Array.make n [] in
        let fill = ref (n - 1) in
        List.iter
          (fun row ->
            rows.(!fill) <- row;
            decr fill)
          t.rows;
        let sizes = Array.make n 0 in
        let meta_totals = Array.make n 0 in
        let total_len = ref 0 in
        Array.iteri
          (fun i row ->
            let size = ref 0 in
            let meta = ref 0 in
            List.iter
              (fun c ->
                size := !size + cell_compact_size c;
                meta := !meta + cell_meta_compact_size c)
              row;
            sizes.(i) <- !size;
            meta_totals.(i) <- !meta;
            total_len := !total_len + !size)
          rows;
        let cols = index_cols_of t in
        let indexed = cols <> [] in
        let packed =
          indexed
          && (n = 0 || !total_len / n <= packed_max_avg_row)
        in
        (* 'P' entry bound: key part at most max(11, compact
           key) (tag + 10-byte zigzag delta), offset + row
           length varints at most 15, metadata exact.  When
           every bound fits u8 the packed build cannot fall
           back, so per-row checksums are never read. *)
        let packed_guaranteed =
          packed
          && Array.for_all
               (fun i ->
                 List.for_all
                   (fun col ->
                     let key = List.nth rows.(i) col in
                     meta_totals.(i) - cell_meta_compact_size key
                     + max 11 (cell_compact_size key)
                     + 15
                     <= 255)
                   cols)
               (Array.init n (fun i -> i))
        in
        (* segment grouping, same caps as phase 25/37 *)
        let segments = ref [] in
        let start = ref 0 in
        let count = ref 0 in
        let len = ref 5 in
        for i = 0 to n - 1 do
          let add = uvarint_len sizes.(i) + sizes.(i) in
          if
            !count > 0
            && (!count >= segment_max_rows
                || !len + add > segment_max_bytes)
          then begin
            segments := (!start, !count, !len) :: !segments;
            start := i;
            count := 1;
            len := 5 + add
          end
          else begin
            incr count;
            len := !len + add
          end
        done;
        if !count > 0 then
          segments := (!start, !count, !len) :: !segments;
        let canonical = Array.of_list (List.rev !segments) in
        (* phase 142: an append-only table keeps its base
           segment frames as a prefix and groups only the
           appended rows into new segments, provided the
           packed decision still matches the base
           segments (their chunk tables are carried in
           the directory), every base segment's payload
           length matches the prefix row sizes exactly
           (the rows really are the snapshot prefix), and
           the segment count has not drifted more than
           eight past the canonical grouping (repeated
           one-row append rounds regroup whole instead of
           fragmenting without bound).  Any doubt keeps
           the canonical whole-table plan *)
        let prefix =
          match decision with
          | Prefix_reuse base_segments
            when Array.length base_segments > 0
                 && Array.length base_segments
                    <= Array.length canonical + 8
                 && packed
                    = (base_segments.(0).seg_chunks <> "") ->
              let base_rows =
                Array.fold_left
                  (fun acc seg -> acc + seg.seg_rows)
                  0 base_segments
              in
              if base_rows <= 0 || base_rows >= n then None
              else begin
                let first = ref 0 in
                let lengths_ok =
                  Array.for_all
                    (fun seg ->
                      let len = ref 5 in
                      for k = 0 to seg.seg_rows - 1 do
                        let i = !first + k in
                        len :=
                          !len + uvarint_len sizes.(i) + sizes.(i)
                      done;
                      first := !first + seg.seg_rows;
                      !len = seg.seg_len)
                    base_segments
                in
                if not lengths_ok then None
                else begin
                  (* group only the appended rows, same caps *)
                  let appended = ref [] in
                  let start = ref base_rows in
                  let count = ref 0 in
                  let len = ref 5 in
                  for i = base_rows to n - 1 do
                    let add = uvarint_len sizes.(i) + sizes.(i) in
                    if
                      !count > 0
                      && (!count >= segment_max_rows
                          || !len + add > segment_max_bytes)
                    then begin
                      appended :=
                        (!start, !count, !len) :: !appended;
                      start := i;
                      count := 1;
                      len := 5 + add
                    end
                    else begin
                      incr count;
                      len := !len + add
                    end
                  done;
                  if !count > 0 then
                    appended :=
                      (!start, !count, !len) :: !appended;
                  let first = ref 0 in
                  let prefix_segments =
                    Array.map
                      (fun seg ->
                        let entry =
                          (!first, seg.seg_rows, seg.seg_len)
                        in
                        first := !first + seg.seg_rows;
                        entry)
                      base_segments
                  in
                  Some
                    ( base_segments,
                      Array.append prefix_segments
                        (Array.of_list (List.rev !appended)) )
                end
              end
          | _ -> None
        in
        let segments, prefix_reuse, seg_offsets, chunk_tables =
          match prefix with
          | Some (base_segments, segments) ->
              ( segments,
                base_segments,
                Array.init (Array.length segments) (fun si ->
                    if si < Array.length base_segments then
                      base_segments.(si).seg_offset
                    else 0),
                Array.init (Array.length segments) (fun si ->
                    if si < Array.length base_segments then
                      base_segments.(si).seg_chunks
                    else "") )
          | None ->
              ( canonical,
                [||],
                Array.make (Array.length canonical) 0,
                Array.make (Array.length canonical) "" )
        in
        let span_offsets =
          if indexed then Array.make n 0 else [||]
        in
        (* phase 142: prefix rows keep their old absolute
           offsets; the row layout inside a reused
           segment is determined by the row sizes, which
           the length check above just pinned.  Per-row
           checksums, when the index build needs them,
           are filled from the reused bytes at write
           time *)
        Array.iteri
          (fun si seg ->
            if indexed then begin
              let first, seg_rows, _ = segments.(si) in
              let pos = ref 5 in
              for k = 0 to seg_rows - 1 do
                let i = first + k in
                span_offsets.(i) <-
                  seg.seg_offset + 4 + !pos + uvarint_len sizes.(i);
                pos := !pos + uvarint_len sizes.(i) + sizes.(i)
              done
            end)
          prefix_reuse;
        { tp_table = t;
          tp_rows = rows;
          tp_sizes = sizes;
          tp_meta_totals = meta_totals;
          tp_segments = segments;
          tp_seg_offsets = seg_offsets;
          tp_packed = packed;
          tp_need_checksum = indexed && not packed_guaranteed;
          tp_indexed = indexed;
          tp_chunk_tables = chunk_tables;
          tp_span_offsets = span_offsets;
          tp_span_lens = if indexed then Array.copy sizes else [||];
          tp_span_checksums =
            if indexed && not packed_guaranteed then
              Bytes.create (8 * n)
            else Bytes.empty;
          tp_reuse = None;
          tp_prefix_reuse = prefix_reuse;
          tp_base_rows = 0 })
      db.tables
  in
  let chunk_table_len tp payload_len =
    if tp.tp_packed then
      ((payload_len + seg_chunk_bytes - 1) / seg_chunk_bytes) * 8
    else 0
  in
  let dir_len =
    let acc = ref (1 + 8 + 4) in
    List.iter
      (fun tp ->
        let t = tp.tp_table in
        acc := !acc + 4 + String.length t.name + 4;
        List.iter
          (fun c -> acc := !acc + 4 + String.length c)
          t.columns;
        acc := !acc + 4 + 4;
        Array.iter
          (fun (_, _, payload_len) ->
            acc := !acc + 8 + 4 + 4 + 4 + chunk_table_len tp payload_len)
          tp.tp_segments)
      plans;
    acc := !acc + 4;
    List.iter
      (fun (ki, _, _) ->
        acc :=
          !acc + 4 + String.length ki.ki_table + 4
          + String.length ki.ki_column + 8 + 4)
      indexes;
    !acc
  in
  let header_frame = frame (header_payload db) in
  let dir_offset = String.length magic_v7 + String.length header_frame in
  (* phase 138: reserve directory slack on a contiguous
     write.  Directory growth between compactions is
     dominated by packed chunk tables (8 bytes per 256
     payload bytes appended to changed tables), so a
     quarter of the directory -- capped at 64 KiB, and
     none while the directory is small enough that a
     full rebuild is cheap -- absorbs many append rounds
     before the fallback re-reserves it.  The hole is
     sparse (the writer seeks past it) and no reader
     assumes frames start right after the directory.
     Phase 142: a small directory over large unpacked
     segments (no chunk tables to inflate it) still
     reserves a page -- an append round grows the
     directory by a segment entry, and without slack
     that growth alone would block prefix reuse and
     force the full rebuild the slack exists to avoid;
     a genuinely tiny snapshot keeps no slack *)
  let dir_slack =
    match preserve_from with
    | Some _ -> 0
    | None ->
        if dir_len >= 8192 then min 65536 (dir_len / 4)
        else begin
          let segment_bytes =
            List.fold_left
              (fun acc tp ->
                Array.fold_left
                  (fun a (_, _, payload_len) -> a + payload_len)
                  acc tp.tp_segments)
              0 plans
          in
          if segment_bytes >= 1024 * 1024 then 4096 else 0
        end
  in
  let pos =
    ref
      (match preserve_from with
       | Some cursor -> cursor
       | None -> dir_offset + 4 + dir_len + 8 + dir_slack)
  in
  List.iter
    (fun tp ->
      if tp.tp_reuse = None then
        Array.iteri
          (fun si (_, _, payload_len) ->
            (* phase 142: prefix segments keep their old
               offsets; only appended segments allocate *)
            if si >= Array.length tp.tp_prefix_reuse then begin
              tp.tp_seg_offsets.(si) <- !pos;
              pos := !pos + 4 + payload_len + 8
            end)
          tp.tp_segments)
    plans;
  let plan_of t =
    List.find (fun tp -> tp.tp_table == t) plans
  in
  let pl_indexes =
    List.map
      (fun (ki, t, col) ->
        let tp = plan_of t in
        let reuse_frame =
          match tp.tp_reuse with
          | Some _ -> ki.ki_snap
          | None -> None
        in
        (ki, tp, col, reuse_frame))
      indexes
  in
  let segment_bytes segments =
    Array.fold_left (fun a seg -> a + 4 + seg.seg_len + 8) 0 segments
  in
  let partial_reused_bytes =
    List.fold_left
      (fun acc tp -> acc + segment_bytes tp.tp_prefix_reuse)
      0 plans
  in
  let reused_bytes =
    List.fold_left
      (fun acc tp ->
        match tp.tp_reuse with
        | None -> acc
        | Some segments -> acc + segment_bytes segments)
      partial_reused_bytes plans
    + List.fold_left
        (fun acc (_, _, _, reuse_frame) ->
          match reuse_frame with
          | Some (_, len) -> acc + 4 + len + 8
          | None -> acc)
        0 pl_indexes
  in
  { pl_tables = plans;
    pl_indexes;
    pl_header_frame = header_frame;
    pl_dir_len = dir_len;
    pl_dir_offset = dir_offset;
    pl_dir_slack = dir_slack;
    pl_segments_end = !pos;
    pl_reused_bytes = reused_bytes;
    pl_partial_reused_bytes = partial_reused_bytes }

let snapshot_plan db =
  snapshot_plan_gen db ~reuse:(fun _ -> No_reuse) ~preserve_from:None

(* Phase 148: emit one segment payload piecewise
   instead of building it as one exact-size [Bytes]
   (phase 34 form, up to the ~4 MiB segment cap).
   Every consumer of the payload is sequential: the
   frame trailer is the phase-146 incremental lane64
   over the whole payload, the packed chunk table is
   one lane64 per 256-byte slice in order, and a
   per-row checksum is the lane64 of that row's
   bytes.  Rows are encoded into a bounded 16 KiB
   staging buffer -- row lengths and cell headers
   from a small scratch, text bodies passing through
   in slices (the one copy the whole-string build
   also made) -- and each flush feeds the trailer,
   the chunk table and the row checksums the flushed
   range completes or crosses (a row crossing a flush
   boundary, or larger than the staging buffer, gets
   an incremental lane64; a row inside one flush is
   checksummed in place).  Flushes start at multiples
   of the staging size, itself a multiple of the
   256-byte chunk, so chunks are slices of a flush.
   Absolute row spans and checksums are recorded into
   the plan arrays exactly as the whole-string build
   recorded them; the emitted bytes are identical.
   Returns the frame trailer. *)
let emit_segment_payload tp seg_idx emit =
  let first, count, payload_len = tp.tp_segments.(seg_idx) in
  let seg_offset = tp.tp_seg_offsets.(seg_idx) in
  let staging = Bytes.create 16384 in
  let staging_str = Bytes.unsafe_to_string staging in
  let staged = ref 0 in
  let flushed = ref 0 in
  let trailer = lane64_stream_create payload_len in
  let chunk_table =
    if tp.tp_packed then
      Bytes.create
        (((payload_len + seg_chunk_bytes - 1) / seg_chunk_bytes)
         * 8)
    else Bytes.empty
  in
  let chunk_idx = ref 0 in
  (* row checksums not yet completed by a flush:
     (row index, payload start, payload stop, stream
     once the row crosses a flush boundary) *)
  let pending = Queue.create () in
  let flush () =
    let len = !staged in
    let fs = !flushed in
    let fe = fs + len in
    if tp.tp_packed then begin
      let off = ref 0 in
      while !off < len do
        let clen = min seg_chunk_bytes (len - !off) in
        Bytes.set_int64_be chunk_table (8 * !chunk_idx)
          (lane64_sub staging_str !off clen);
        incr chunk_idx;
        off := !off + clen
      done
    end;
    let rec drain () =
      match Queue.peek_opt pending with
      | Some (i, start, stop, stream)
        when start < fe || stop <= fe ->
          let lo = max start fs in
          let hi = min stop fe in
          if stop <= fe then begin
            ignore (Queue.pop pending);
            (match !stream with
             | None ->
                 assert (start >= fs);
                 Bytes.set_int64_be tp.tp_span_checksums (8 * i)
                   (lane64_sub staging_str (start - fs)
                      (stop - start))
             | Some st ->
                 lane64_stream_feed st staging_str (lo - fs)
                   (hi - lo);
                 Bytes.blit_string (lane64_stream_finish st) 0
                   tp.tp_span_checksums (8 * i) 8);
            drain ()
          end
          else begin
            (* the row crosses this flush; later rows
               start later still, so stop here *)
            let st =
              match !stream with
              | Some st -> st
              | None ->
                  let st =
                    lane64_stream_create (stop - start)
                  in
                  stream := Some st;
                  st
            in
            lane64_stream_feed st staging_str (lo - fs) (hi - lo)
          end
      | _ -> ()
    in
    drain ();
    if len > 0 then begin
      lane64_stream_feed trailer staging_str 0 len;
      emit staging_str 0 len
    end;
    flushed := fe;
    staged := 0
  in
  let add_piece s off len =
    let off = ref off in
    let len = ref len in
    while !len > 0 do
      let take = min (Bytes.length staging - !staged) !len in
      Bytes.blit_string s !off staging !staged take;
      staged := !staged + take;
      off := !off + take;
      len := !len - take;
      if !staged = Bytes.length staging then flush ()
    done
  in
  let scratch = Bytes.create 16 in
  let scratch_str = Bytes.unsafe_to_string scratch in
  Bytes.set scratch 0 'S';
  Bytes.set_int32_be scratch 1 (Int32.of_int count);
  add_piece scratch_str 0 5;
  let pos = ref 5 in
  for k = 0 to count - 1 do
    (* phase 144: segment first-row fields are global;
       the row arrays start at [tp_base_rows] *)
    let i = first + k - tp.tp_base_rows in
    let size = tp.tp_sizes.(i) in
    let start = !pos + uvarint_len size in
    if tp.tp_indexed then begin
      tp.tp_span_offsets.(i) <- seg_offset + 4 + start;
      if tp.tp_need_checksum then
        Queue.push (i, start, start + size, ref None) pending
    end;
    add_piece scratch_str 0 (write_uvarint_bytes scratch 0 size);
    List.iter
      (fun cell ->
        match cell with
        | Text s ->
            (* header mirrors [write_cell_compact_bytes];
               the body passes through the staging buffer *)
            let len = String.length s in
            if len <= 239 then begin
              Bytes.set scratch 0 (Char.chr (16 + len));
              add_piece scratch_str 0 1
            end
            else begin
              Bytes.set scratch 0 '\009';
              add_piece scratch_str 0
                (write_uvarint_bytes scratch 1 len)
            end;
            add_piece s 0 len
        | Null | Int _ ->
            add_piece scratch_str 0
              (write_cell_compact_bytes scratch 0 cell))
      tp.tp_rows.(i);
    pos := start + size
  done;
  assert (!pos = payload_len);
  flush ();
  assert (!flushed = payload_len);
  assert (Queue.is_empty pending);
  if tp.tp_packed then begin
    assert (!chunk_idx = Bytes.length chunk_table / 8);
    tp.tp_chunk_tables.(seg_idx) <-
      Bytes.unsafe_to_string chunk_table
  end;
  lane64_stream_finish trailer

(* Phase 146: emit the directory payload as pieces
   instead of building it as one string: the small
   header fields accumulate in one small buffer
   (flushed before each chunk table and at the end)
   and each chunk table -- the bulk of the directory,
   8 bytes per 256 payload bytes -- is emitted as the
   string the plan already holds, never copied.  The
   pieces in order are byte-identical to the payload
   the whole-string build produced; their total
   length is [plan.pl_dir_len]. *)
let emit_directory_pieces plan snapshot_end index_offsets emit =
  let buf = Buffer.create 256 in
  let flush () =
    if Buffer.length buf > 0 then begin
      emit (Buffer.contents buf) 0 (Buffer.length buf);
      Buffer.clear buf
    end
  in
  Buffer.add_char buf 'G';
  put_u64 buf snapshot_end;
  put_u32 buf (List.length plan.pl_tables);
  List.iter
    (fun tp ->
      let t = tp.tp_table in
      put_str buf t.name;
      put_u32 buf (List.length t.columns);
      List.iter (put_str buf) t.columns;
      put_u32 buf t.row_count;
      put_u32 buf (Array.length tp.tp_segments);
      Array.iteri
        (fun si (_, seg_rows, payload_len) ->
          put_u64 buf tp.tp_seg_offsets.(si);
          put_u32 buf payload_len;
          put_u32 buf seg_rows;
          let chunk_table = tp.tp_chunk_tables.(si) in
          put_u32 buf (String.length chunk_table / 8);
          flush ();
          if chunk_table <> "" then
            emit chunk_table 0 (String.length chunk_table))
        tp.tp_segments)
    plan.pl_tables;
  put_u32 buf (List.length plan.pl_indexes);
  List.iter2
    (fun (ki, _, _, _) (offset, len) ->
      put_str buf ki.ki_table;
      put_str buf ki.ki_column;
      put_u64 buf offset;
      put_u32 buf len)
    plan.pl_indexes index_offsets;
  flush ()

(* Phase 149: a rebuilt index payload is prepared as
   an exact length plus an emit function instead of
   one materialized string.  The index directory
   precedes the blocks it checksums, so a single
   sequential pass cannot write it; but entry lengths
   are exact before any encoding (the phase-43
   length pass for 'P'/'U', analytic lengths for
   'V'/'W'), so each block is encoded twice through
   a bounded 16 KiB staging buffer -- once in
   [prepare_index_payload] / [prepare_merged_index]
   feeding only its incremental lane64 for the
   directory, once at emit time writing the bytes.
   The header, its MD5 and the directory (one entry
   per 512-entry block, small next to the blocks)
   are the only payload-sized pieces retained, as
   one exact-size directory [Bytes].  Copied merge
   blocks emit as slices of the verified old payload
   the merge already holds.  The emitted bytes are
   identical to the whole-string build. *)
type prepared_index = {
  pi_len : int;
  pi_emit : (string -> int -> int -> unit) -> unit;
}

type index_staging = {
  is_buf : Bytes.t;
  is_str : string;
  is_scratch : Bytes.t;
  is_scratch_str : string;
  mutable is_len : int;
  mutable is_count : int;
  mutable is_sink : string -> int -> int -> unit;
}

let index_staging_create () =
  let buf = Bytes.create 16384 in
  let scratch = Bytes.create 4096 in
  { is_buf = buf;
    is_str = Bytes.unsafe_to_string buf;
    is_scratch = scratch;
    is_scratch_str = Bytes.unsafe_to_string scratch;
    is_len = 0;
    is_count = 0;
    is_sink = (fun _ _ _ -> ()) }

let index_staging_begin st sink =
  st.is_len <- 0;
  st.is_count <- 0;
  st.is_sink <- sink

let index_staging_flush st =
  if st.is_len > 0 then begin
    st.is_sink st.is_str 0 st.is_len;
    st.is_count <- st.is_count + st.is_len;
    st.is_len <- 0
  end

let rec index_staging_add st s off len =
  if len > 0 then begin
    let take = min (Bytes.length st.is_buf - st.is_len) len in
    Bytes.blit_string s off st.is_buf st.is_len take;
    st.is_len <- st.is_len + take;
    if st.is_len = Bytes.length st.is_buf then
      index_staging_flush st;
    index_staging_add st s (off + take) (len - take)
  end

(* small encoded pieces (headers, varints, metadata)
   are built in the scratch and staged; text bodies
   pass through the staging buffer in slices *)
let index_staging_scratch st len =
  index_staging_add st st.is_scratch_str 0 len

let emit_cell_compact_staged st = function
  | Text s ->
      let len = String.length s in
      if len <= 239 then begin
        Bytes.set st.is_scratch 0 (Char.chr (16 + len));
        index_staging_scratch st 1
      end
      else begin
        Bytes.set st.is_scratch 0 '\009';
        index_staging_scratch st
          (write_uvarint_bytes st.is_scratch 1 len)
      end;
      index_staging_add st s 0 len
  | (Null | Int _) as cell ->
      index_staging_scratch st
        (write_cell_compact_bytes st.is_scratch 0 cell)

let emit_cell_wide_staged st = function
  | Text s ->
      let len = String.length s in
      Bytes.set st.is_scratch 0 '\002';
      Bytes.set_int32_be st.is_scratch 1 (Int32.of_int len);
      index_staging_scratch st 5;
      index_staging_add st s 0 len
  | (Null | Int _) as cell ->
      index_staging_scratch st
        (write_cell_bytes st.is_scratch 0 cell)

let emit_cell_meta_wide_staged st = function
  | Null ->
      Bytes.set st.is_scratch 0 '\000';
      index_staging_scratch st 1
  | Int i ->
      Bytes.set st.is_scratch 0 '\001';
      index_staging_scratch st
        (write_zigzag_bytes st.is_scratch 1 i)
  | Text s ->
      Bytes.set st.is_scratch 0 '\002';
      index_staging_scratch st
        (write_uvarint_bytes st.is_scratch 1 (String.length s))

(* Assemble a prepared index from its block shape:
   [emit_block st b] encodes block [b] into the
   staging buffer (already begun on the caller's
   sink) and must produce exactly [block_lens.(b)]
   bytes.  Blocks whose checksum is already known
   (copied merge blocks) carry it in
   [known_checksums]; the rest are checksummed by a
   first encoding pass here.  [emit_copied], when
   present, emits a known-checksum block directly to
   the sink instead of encoding it. *)
let assemble_prepared_index ~mode ~wide_dir ki n n_cols
    ~dir_len ~block_lens ~first_keys ~last_keys
    ~known_checksums ~emit_block ~emit_copied =
  let n_blocks = Array.length block_lens in
  let header = Buffer.create 128 in
  Buffer.add_char header mode;
  put_str header ki.ki_table;
  put_str header ki.ki_column;
  put_u32 header n;
  put_u32 header index_block_entries;
  put_u32 header n_blocks;
  put_u32 header dir_len;
  put_u32 header (n_cols - 1);
  let header_prefix = Buffer.contents header in
  let header_len = String.length header_prefix in
  let blocks_start = header_len + 16 + dir_len in
  let total =
    blocks_start + Array.fold_left ( + ) 0 block_lens
  in
  let block_offsets = Array.make n_blocks 0 in
  let pos = ref blocks_start in
  for b = 0 to n_blocks - 1 do
    block_offsets.(b) <- !pos;
    pos := !pos + block_lens.(b)
  done;
  let checksums = Bytes.create (8 * n_blocks) in
  let st = index_staging_create () in
  for b = 0 to n_blocks - 1 do
    match known_checksums.(b) with
    | Some sum -> Bytes.blit_string sum 0 checksums (8 * b) 8
    | None ->
        let stream = lane64_stream_create block_lens.(b) in
        index_staging_begin st (lane64_stream_feed stream);
        emit_block st b;
        index_staging_flush st;
        assert (st.is_count = block_lens.(b));
        Bytes.blit_string (lane64_stream_finish stream) 0
          checksums (8 * b) 8
  done;
  let dir = Bytes.create dir_len in
  let pos = ref 0 in
  for b = 0 to n_blocks - 1 do
    pos :=
      (if wide_dir then write_cell_bytes else
         write_cell_compact_bytes)
        dir !pos first_keys.(b);
    pos :=
      (if wide_dir then write_cell_bytes else
         write_cell_compact_bytes)
        dir !pos last_keys.(b);
    Bytes.set_int32_be dir !pos (Int32.of_int block_offsets.(b));
    Bytes.set_int32_be dir (!pos + 4)
      (Int32.of_int block_lens.(b));
    Bytes.blit checksums (8 * b) dir (!pos + 8) 8;
    pos := !pos + 16
  done;
  assert (!pos = dir_len);
  let dir_str = Bytes.unsafe_to_string dir in
  let md5 = Digest.string (header_prefix ^ dir_str) in
  { pi_len = total;
    pi_emit =
      (fun emit ->
        emit header_prefix 0 header_len;
        emit md5 0 16;
        if dir_len > 0 then emit dir_str 0 dir_len;
        for b = 0 to n_blocks - 1 do
          match (known_checksums.(b), emit_copied) with
          | Some _, Some emit_copied -> emit_copied emit b
          | _ ->
              index_staging_begin st emit;
              emit_block st b;
              index_staging_flush st;
              assert (st.is_count = block_lens.(b))
        done) }

(* Prepare one covering sorted index payload: phase
   38 'P' packed (small-row tables), else phase 37
   'U' compact when every block fits u16 entry
   offsets, else phase 33 'V' slim when row offsets
   fit u32 and blocks fit u16, else phase 32 'W'.
   [rows] are cell arrays in insertion order; spans
   are the plan's parallel arrays. *)
let prepare_index_payload ~packed_allowed ki col n_cols rows tp =
  let n = Array.length rows in
  let span_offsets = tp.tp_span_offsets in
  let span_lens = tp.tp_span_lens in
  let keys = Array.map (fun row -> row.(col)) rows in
  let order = Array.init n (fun i -> i) in
  let already_sorted = ref true in
  for i = 1 to n - 1 do
    if compare_cell keys.(i - 1) keys.(i) > 0 then
      already_sorted := false
  done;
  if not !already_sorted then
    Array.sort
      (fun a b ->
        let c = compare_cell keys.(a) keys.(b) in
        if c <> 0 then c else compare a b)
      order;
  let n_blocks =
    if n = 0 then 0
    else (n + index_block_entries - 1) / index_block_entries
  in
  let meta_size seq =
    tp.tp_meta_totals.(seq) - cell_meta_compact_size keys.(seq)
  in
  let offset_part_len i seq prev_offset =
    if i mod 16 = 0 then uvarint_len span_offsets.(seq)
    else
      zigzag_len64 (Int64.of_int (span_offsets.(seq) - prev_offset))
  in
  (* exact entry lengths for a compact mode; [None] when
     packed entries exceed the u8 table *)
  let entry_lengths mode =
    let lengths = Array.make n 0 in
    let fits = ref true in
    for b = 0 to n_blocks - 1 do
      let start = b * index_block_entries in
      let count = min index_block_entries (n - start) in
      let base_key = keys.(order.(start)) in
      let prev_offset = ref 0 in
      for i = 0 to count - 1 do
        let seq = order.(start + i) in
        let key_len =
          if mode = 'P' then
            match (base_key, keys.(seq)) with
            | Int base, Int cur ->
                1 + zigzag_len64 (Int64.sub cur base)
            | _ -> cell_compact_size keys.(seq)
          else cell_compact_size keys.(seq)
        in
        let len =
          key_len + offset_part_len i seq !prev_offset
          + uvarint_len span_lens.(seq)
          + (if mode = 'U' then 8 else 0)
          + meta_size seq
        in
        if mode = 'P' && len > 255 then fits := false;
        lengths.(start + i) <- len;
        prev_offset := span_offsets.(seq)
      done
    done;
    if !fits then Some lengths else None
  in
  let block_len mode lengths b =
    let start = b * index_block_entries in
    let count = min index_block_entries (n - start) in
    let entries = ref 0 in
    for i = 0 to count - 1 do
      entries := !entries + lengths.(start + i)
    done;
    4 + ((if mode = 'P' then 1 else 2) * count) + !entries
  in
  let first_keys =
    Array.init n_blocks (fun b -> keys.(order.(b * index_block_entries)))
  in
  let last_keys =
    Array.init n_blocks (fun b ->
        let start = b * index_block_entries in
        let count = min index_block_entries (n - start) in
        keys.(order.(start + count - 1)))
  in
  let assemble_compact mode lengths =
    let block_lens =
      Array.init n_blocks (fun b -> block_len mode lengths b)
    in
    let dir_len =
      Array.fold_left
        (fun acc b ->
          acc + cell_compact_size first_keys.(b)
          + cell_compact_size last_keys.(b) + 16)
        0
        (Array.init n_blocks (fun b -> b))
    in
    let emit_block st b =
      let start = b * index_block_entries in
      let count = min index_block_entries (n - start) in
      let header_bytes =
        4 + ((if mode = 'P' then 1 else 2) * count)
      in
      Bytes.set_int32_be st.is_scratch 0 (Int32.of_int count);
      let rel = ref header_bytes in
      for i = 0 to count - 1 do
        let len = lengths.(start + i) in
        if mode = 'P' then
          Bytes.set st.is_scratch (4 + i) (Char.chr len)
        else
          Bytes.set_uint16_be st.is_scratch (4 + (2 * i)) !rel;
        rel := !rel + len
      done;
      assert (!rel = block_lens.(b));
      index_staging_scratch st header_bytes;
      let base_key = keys.(order.(start)) in
      let prev_offset = ref 0 in
      for i = 0 to count - 1 do
        let seq = order.(start + i) in
        (if mode = 'P' then
           match (base_key, keys.(seq)) with
           | Int base_v, Int cur ->
               Bytes.set st.is_scratch 0 '\010';
               index_staging_scratch st
                 (write_zigzag_bytes st.is_scratch 1
                    (Int64.sub cur base_v))
           | _ -> emit_cell_compact_staged st keys.(seq)
         else emit_cell_compact_staged st keys.(seq));
        if i mod 16 = 0 then
          index_staging_scratch st
            (write_uvarint_bytes st.is_scratch 0
               span_offsets.(seq))
        else
          index_staging_scratch st
            (write_zigzag_bytes st.is_scratch 0
               (Int64.of_int (span_offsets.(seq) - !prev_offset)));
        prev_offset := span_offsets.(seq);
        index_staging_scratch st
          (write_uvarint_bytes st.is_scratch 0 span_lens.(seq));
        if mode = 'U' then
          index_staging_add st
            (Bytes.unsafe_to_string tp.tp_span_checksums)
            (8 * seq) 8;
        let row = rows.(seq) in
        for j = 0 to Array.length row - 1 do
          if j <> col then
            index_staging_scratch st
              (write_cell_meta_compact_bytes st.is_scratch 0
                 row.(j))
        done
      done
    in
    assemble_prepared_index ~mode ~wide_dir:false ki n n_cols
      ~dir_len ~block_lens ~first_keys ~last_keys
      ~known_checksums:(Array.make n_blocks None)
      ~emit_block ~emit_copied:None
  in
  (* 'V'/'W' wide form (fallback widths only): entry
     lengths are analytic, so the same two-pass
     staging replaces the per-block [Buffer]s *)
  let cell_wide_size = function
    | Null -> 1
    | Int _ -> 9
    | Text s -> 5 + String.length s
  in
  let cell_meta_wide_size = function
    | Null -> 1
    | Int i -> 1 + zigzag_len64 i
    | Text s -> 1 + uvarint_len (String.length s)
  in
  let wide_entry_len slim seq =
    let meta = ref 0 in
    let row = rows.(seq) in
    for j = 0 to Array.length row - 1 do
      if j <> col then
        meta := !meta + cell_meta_wide_size row.(j)
    done;
    cell_wide_size keys.(seq)
    + (if slim then 4 else 8)
    + (if slim then uvarint_len span_lens.(seq) else 4) + 8
    + (if slim then 0 else 4)
    + !meta
  in
  let wide_block_lens slim =
    Array.init n_blocks (fun b ->
        let start = b * index_block_entries in
        let count = min index_block_entries (n - start) in
        let entries = ref 0 in
        for i = 0 to count - 1 do
          entries :=
            !entries + wide_entry_len slim order.(start + i)
        done;
        4 + ((if slim then 2 else 4) * count) + !entries)
  in
  let assemble_wide slim =
    let mode = if slim then 'V' else 'W' in
    let block_lens = wide_block_lens slim in
    let dir_len =
      Array.fold_left
        (fun acc b ->
          acc + cell_wide_size first_keys.(b)
          + cell_wide_size last_keys.(b) + 16)
        0
        (Array.init n_blocks (fun b -> b))
    in
    let emit_block st b =
      let start = b * index_block_entries in
      let count = min index_block_entries (n - start) in
      let header_bytes = 4 + ((if slim then 2 else 4) * count) in
      Bytes.set_int32_be st.is_scratch 0 (Int32.of_int count);
      let rel = ref header_bytes in
      for i = 0 to count - 1 do
        if slim then
          Bytes.set_uint16_be st.is_scratch (4 + (2 * i)) !rel
        else
          Bytes.set_int32_be st.is_scratch (4 + (4 * i))
            (Int32.of_int !rel);
        rel := !rel + wide_entry_len slim order.(start + i)
      done;
      assert (!rel = block_lens.(b));
      index_staging_scratch st header_bytes;
      for i = 0 to count - 1 do
        let seq = order.(start + i) in
        emit_cell_wide_staged st keys.(seq);
        if slim then begin
          Bytes.set_int32_be st.is_scratch 0
            (Int32.of_int span_offsets.(seq));
          index_staging_scratch st 4
        end
        else begin
          Bytes.set_int64_be st.is_scratch 0
            (Int64.of_int span_offsets.(seq));
          index_staging_scratch st 8
        end;
        if slim then
          index_staging_scratch st
            (write_uvarint_bytes st.is_scratch 0 span_lens.(seq))
        else begin
          Bytes.set_int32_be st.is_scratch 0
            (Int32.of_int span_lens.(seq));
          index_staging_scratch st 4
        end;
        index_staging_add st
          (Bytes.unsafe_to_string tp.tp_span_checksums)
          (8 * seq) 8;
        if not slim then begin
          Bytes.set_int32_be st.is_scratch 0 (Int32.of_int seq);
          index_staging_scratch st 4
        end;
        let row = rows.(seq) in
        for j = 0 to Array.length row - 1 do
          if j <> col then
            emit_cell_meta_wide_staged st row.(j)
        done
      done
    in
    assemble_prepared_index ~mode ~wide_dir:true ki n n_cols
      ~dir_len ~block_lens ~first_keys ~last_keys
      ~known_checksums:(Array.make n_blocks None)
      ~emit_block ~emit_copied:None
  in
  match if packed_allowed then entry_lengths 'P' else None with
  | Some lengths -> assemble_compact 'P' lengths
  | None -> (
      match entry_lengths 'U' with
      | Some lengths
        when Array.for_all
               (fun b -> block_len 'U' lengths b < 65536)
               (Array.init n_blocks (fun b -> b)) ->
          assert (Bytes.length tp.tp_span_checksums = 8 * n);
          assemble_compact 'U' lengths
      | _ ->
          let offsets_fit =
            Array.for_all
              (fun offset -> offset < 0x1_0000_0000)
              span_offsets
          in
          if
            offsets_fit
            && Array.for_all
                 (fun len -> len < 65536)
                 (wide_block_lens true)
          then assemble_wide true
          else assemble_wide false)

(* Phase 150: journal op payloads are emitted
   piecewise, never built whole.  Lengths are exact
   before any encoding (fixed cell tags, u32be string
   lengths -- the [put_cell] shape [cell_size]
   already measures), so [save_append] knows the
   frame length up front and streams the payload
   through a bounded staging buffer feeding the
   incremental lane64, instead of building one
   payload string per op, copying them into the 'A'
   batch payload, and copying that into the frame
   string again.  [emit] consumes each piece
   synchronously (staging copy, lane feed or write),
   so small fields share one scratch [Bytes] and
   text bodies pass through as slices of the rows
   already in memory.  The emitted bytes are exactly
   what the whole-string build produced. *)
let row_payload_len row =
  List.fold_left (fun acc c -> acc + cell_size c) 0 row

let op_payload_len = function
  | JCreate (name, columns) ->
      1 + (4 + String.length name) + 4
      + List.fold_left
          (fun acc c -> acc + 4 + String.length c)
          0 columns
  | JInsert (name, row) | JDelete (name, row) ->
      1 + (4 + String.length name) + 4 + row_payload_len row
  | JCreateIndex (name, column) ->
      1 + (4 + String.length name) + (4 + String.length column)
  | JKeyedBatch (name, key_column, entries) ->
      1 + (4 + String.length name)
      + (4 + String.length key_column) + 4
      + List.fold_left
          (fun acc (key, row) ->
            acc + cell_size key + 4 + row_payload_len row)
          0 entries
  | JKeyedDeleteBatch (name, key_column, keys) ->
      1 + (4 + String.length name)
      + (4 + String.length key_column) + 4
      + List.fold_left (fun acc k -> acc + cell_size k) 0 keys
  | JReplace (name, old_row, new_row) ->
      1 + (4 + String.length name) + 4 + row_payload_len old_row
      + 4 + row_payload_len new_row

let batch_payload_len ops =
  List.fold_left
    (fun acc op -> acc + 4 + op_payload_len op)
    5 ops

let emit_u32 emit scratch n =
  Bytes.set_int32_be scratch 0 (Int32.of_int n);
  emit (Bytes.unsafe_to_string scratch) 0 4

let emit_str emit scratch s =
  emit_u32 emit scratch (String.length s);
  emit s 0 (String.length s)

let emit_cell emit scratch = function
  | Null -> emit "\000" 0 1
  | Int i ->
      Bytes.set scratch 0 '\001';
      Bytes.set_int64_be scratch 1 i;
      emit (Bytes.unsafe_to_string scratch) 0 9
  | Text s ->
      emit "\002" 0 1;
      emit_str emit scratch s

let emit_row emit scratch row =
  List.iter (emit_cell emit scratch) row

let emit_op_payload emit scratch = function
  | JCreate (name, columns) ->
      emit "C" 0 1;
      emit_str emit scratch name;
      emit_u32 emit scratch (List.length columns);
      List.iter (emit_str emit scratch) columns
  | JInsert (name, row) ->
      emit "I" 0 1;
      emit_str emit scratch name;
      emit_u32 emit scratch (List.length row);
      emit_row emit scratch row
  | JDelete (name, row) ->
      emit "D" 0 1;
      emit_str emit scratch name;
      emit_u32 emit scratch (List.length row);
      emit_row emit scratch row
  | JCreateIndex (name, column) ->
      emit "K" 0 1;
      emit_str emit scratch name;
      emit_str emit scratch column
  | JKeyedBatch (name, key_column, entries) ->
      emit "B" 0 1;
      emit_str emit scratch name;
      emit_str emit scratch key_column;
      emit_u32 emit scratch (List.length entries);
      List.iter
        (fun (key, row) ->
          emit_cell emit scratch key;
          emit_u32 emit scratch (List.length row);
          emit_row emit scratch row)
        entries
  | JKeyedDeleteBatch (name, key_column, keys) ->
      emit "E" 0 1;
      emit_str emit scratch name;
      emit_str emit scratch key_column;
      emit_u32 emit scratch (List.length keys);
      List.iter (emit_cell emit scratch) keys
  | JReplace (name, old_row, new_row) ->
      emit "R" 0 1;
      emit_str emit scratch name;
      emit_u32 emit scratch (List.length old_row);
      emit_row emit scratch old_row;
      emit_u32 emit scratch (List.length new_row);
      emit_row emit scratch new_row

(* Phase 36: one save appends as one frame.  A save carrying
   several journal ops (e.g. a kv replace journals delete +
   insert) used to append one frame per op, so a crash
   landing between frames half-applied the save.  Multi-op
   saves now wrap their op payloads in a single 'A' frame
   (u32be op count, then u32be length + payload per op):
   a torn append drops the whole save, never part of it.
   Single-op saves keep their bare op frame, so files stay
   readable by older builds until a multi-op save lands;
   an older build meeting an 'A' frame fails the load
   honestly (bad log record type), never misreads it. *)
let emit_batch_payload emit scratch ops =
  emit "A" 0 1;
  emit_u32 emit scratch (List.length ops);
  List.iter
    (fun op ->
      emit_u32 emit scratch (op_payload_len op);
      emit_op_payload emit scratch op)
    ops

exception Corrupt of string
exception Unsupported of string

(* Phase 71: a write that returns 0 is an io failure,
   not file corruption; it used to ride [Corrupt] and
   would have been misclassified.  Handlers keep the
   historical "short write" message. *)
exception Short_write

(* Phase 85: run a lazy-read query body, classifying at
   the raise site: segment/index validation failures are
   [Corrupt_file], OS refusals on the lazy read are
   [Io_error], an already-classified failure (materialize)
   passes through with its own kind.  Messages are the
   historical query messages verbatim. *)
let with_query_classified f =
  try Ok (f ())
  with
  | Classified_error e -> Error e
  | Corrupt msg ->
      Error (classified Corrupt_file ("corrupt db file: " ^ msg))
  | Unix.Unix_error (e, _, _) ->
      Error (classified Io_error ("load: " ^ Unix.error_message e))

(* Cursor over one payload / v1 body. *)
type cursor = { data : string; mutable pos : int }

let need cur n =
  if n < 0 || cur.pos + n > String.length cur.data then
    raise (Corrupt "truncated")

let get_u32 cur =
  need cur 4;
  let v =
    (Char.code cur.data.[cur.pos] lsl 24)
    lor (Char.code cur.data.[cur.pos + 1] lsl 16)
    lor (Char.code cur.data.[cur.pos + 2] lsl 8)
    lor Char.code cur.data.[cur.pos + 3]
  in
  cur.pos <- cur.pos + 4;
  if v < 0 then raise (Corrupt "length overflow");
  v

let get_u64 cur =
  let hi = get_u32 cur in
  let lo = get_u32 cur in
  if hi > 0x1fffff then raise (Corrupt "offset overflow");
  (hi lsl 32) lor lo

let get_str cur =
  let n = get_u32 cur in
  need cur n;
  let s = String.sub cur.data cur.pos n in
  cur.pos <- cur.pos + n;
  s

let get_cell cur =
  need cur 1;
  let tag = cur.data.[cur.pos] in
  cur.pos <- cur.pos + 1;
  match tag with
  | '\000' -> Null
  | '\001' ->
      need cur 8;
      let v = String.get_int64_be cur.data cur.pos in
      cur.pos <- cur.pos + 8;
      Int v
  | '\002' ->
      let s = get_str cur in
      if String.length s > max_cell_bytes then
        raise (Corrupt "cell over bound");
      Text s
  | _ -> raise (Corrupt "bad cell tag")

let get_row cur n_cols = List.init n_cols (fun _ -> get_cell cur)

(* Skip one cell without allocating its text (index segment
   scan extracts only the key cell of each row). *)
let skip_cell cur =
  need cur 1;
  let tag = cur.data.[cur.pos] in
  cur.pos <- cur.pos + 1;
  match tag with
  | '\000' -> ()
  | '\001' ->
      need cur 8;
      cur.pos <- cur.pos + 8
  | '\002' ->
      let n = get_u32 cur in
      if n > max_cell_bytes then raise (Corrupt "cell over bound");
      need cur n;
      cur.pos <- cur.pos + n
  | _ -> raise (Corrupt "bad cell tag")

(* Phase 29 covering-index metadata decoding (varint /
   zigzag, see put_uvarint).  Overlong or overflowing
   encodings are corruption, not values. *)
let get_uvarint cur =
  let rec go shift acc =
    need cur 1;
    let b = Char.code cur.data.[cur.pos] in
    cur.pos <- cur.pos + 1;
    (* 10th byte (shift 63) may only carry bit 63 *)
    if shift > 63 || (shift = 63 && b > 1) then
      raise (Corrupt "varint overflow");
    let acc =
      Int64.logor acc
        (Int64.shift_left (Int64.of_int (b land 0x7f)) shift)
    in
    if b land 0x80 = 0 then acc else go (shift + 7) acc
  in
  go 0 0L

let get_zigzag cur =
  let v = get_uvarint cur in
  Int64.logxor (Int64.shift_right_logical v 1)
    (Int64.neg (Int64.logand v 1L))

let get_cell_meta cur =
  need cur 1;
  let tag = cur.data.[cur.pos] in
  cur.pos <- cur.pos + 1;
  match tag with
  | '\000' -> Meta_null
  | '\001' -> Meta_int (get_zigzag cur)
  | '\002' ->
      let n = get_uvarint cur in
      if n < 0L || n > Int64.of_int max_cell_bytes then
        raise (Corrupt "meta text length out of range");
      Meta_text_len (Int64.to_int n)
  | _ -> raise (Corrupt "bad meta tag")

(* Phase 31: skip one metadata cell without decoding its
   value (full-row probes do not need covering metadata).
   Shape and bounds are still checked; the block checksum
   has already covered the bytes. *)
let skip_cell_meta cur =
  need cur 1;
  let tag = cur.data.[cur.pos] in
  cur.pos <- cur.pos + 1;
  match tag with
  | '\000' -> ()
  | '\001' | '\002' ->
      let rec go n =
        if n > 16 then raise (Corrupt "varint overflow");
        need cur 1;
        let b = Char.code cur.data.[cur.pos] in
        cur.pos <- cur.pos + 1;
        if b land 0x80 <> 0 then go (n + 1)
      in
      go 0
  | _ -> raise (Corrupt "bad meta tag")

(* Phase 37 compact cell decoding (see [put_cell_compact]
   for the tag scheme).  Bounds and cell-size checks match
   [get_cell]: over-bound text and reserved tags are
   corruption, never values. *)
(* Phase 41: widths up to 7 bytes decode through a native
   int (the value fits the 63-bit int with room to spare)
   and box once at the end; the int64 ref loop boxed on
   every byte step, and the probe compares call this per
   binary-search step.  Width 8 keeps the int64 loop. *)
let compact_int_at data pos n =
  if n <= 7 then begin
    let acc = ref 0 in
    for k = 0 to n - 1 do
      acc := (!acc lsl 8) lor Char.code data.[pos + k]
    done;
    let v =
      if Char.code data.[pos] >= 128 then !acc - (1 lsl (8 * n))
      else !acc
    in
    Int64.of_int v
  end
  else begin
    let acc = ref 0L in
    for k = 0 to n - 1 do
      acc :=
        Int64.logor (Int64.shift_left !acc 8)
          (Int64.of_int (Char.code data.[pos + k]))
    done;
    !acc
  end

(* Compare the compact Int at [data.[pos .. pos+n)] with
   [wanted] without boxing the decoded value when both
   sides fit a native int (the probe hot path); identical
   result to [Int64.compare (compact_int_at ..) wanted]. *)
let compact_int_compare data pos n wanted =
  if
    n <= 7
    && wanted >= -4611686018427387904L
    && wanted < 4611686018427387904L
  then begin
    let acc = ref 0 in
    for k = 0 to n - 1 do
      acc := (!acc lsl 8) lor Char.code data.[pos + k]
    done;
    let v =
      if Char.code data.[pos] >= 128 then !acc - (1 lsl (8 * n))
      else !acc
    in
    compare v (Int64.to_int wanted)
  end
  else Int64.compare (compact_int_at data pos n) wanted

let get_cell_compact cur =
  need cur 1;
  let tag = Char.code cur.data.[cur.pos] in
  cur.pos <- cur.pos + 1;
  if tag = 0 then Null
  else if tag >= 1 && tag <= 8 then begin
    need cur tag;
    let v = compact_int_at cur.data cur.pos tag in
    cur.pos <- cur.pos + tag;
    Int v
  end
  else if tag = 9 then begin
    let n = get_uvarint cur in
    if n < 0L || n > Int64.of_int max_cell_bytes then
      raise (Corrupt "cell over bound");
    let n = Int64.to_int n in
    need cur n;
    let s = String.sub cur.data cur.pos n in
    cur.pos <- cur.pos + n;
    Text s
  end
  else if tag >= 16 then begin
    let n = tag - 16 in
    need cur n;
    let s = String.sub cur.data cur.pos n in
    cur.pos <- cur.pos + n;
    Text s
  end
  else raise (Corrupt "bad compact cell tag")

let skip_cell_compact cur =
  need cur 1;
  let tag = Char.code cur.data.[cur.pos] in
  cur.pos <- cur.pos + 1;
  if tag = 0 then ()
  else if tag >= 1 && tag <= 8 then begin
    need cur tag;
    cur.pos <- cur.pos + tag
  end
  else if tag = 9 then begin
    let n = get_uvarint cur in
    if n < 0L || n > Int64.of_int max_cell_bytes then
      raise (Corrupt "cell over bound");
    need cur (Int64.to_int n);
    cur.pos <- cur.pos + Int64.to_int n
  end
  else if tag >= 16 then begin
    need cur (tag - 16);
    cur.pos <- cur.pos + (tag - 16)
  end
  else raise (Corrupt "bad compact cell tag")

let get_cell_meta_compact cur =
  need cur 1;
  let tag = Char.code cur.data.[cur.pos] in
  cur.pos <- cur.pos + 1;
  if tag = 0 then Meta_null
  else if tag >= 1 && tag <= 8 then begin
    need cur tag;
    let v = compact_int_at cur.data cur.pos tag in
    cur.pos <- cur.pos + tag;
    Meta_int v
  end
  else if tag = 9 then begin
    let n = get_uvarint cur in
    if n < 0L || n > Int64.of_int max_cell_bytes then
      raise (Corrupt "meta text length out of range");
    Meta_text_len (Int64.to_int n)
  end
  else if tag >= 16 then Meta_text_len (tag - 16)
  else raise (Corrupt "bad compact meta tag")

let skip_cell_meta_compact cur =
  need cur 1;
  let tag = Char.code cur.data.[cur.pos] in
  cur.pos <- cur.pos + 1;
  if tag = 0 || tag >= 16 then ()
  else if tag >= 1 && tag <= 8 then begin
    need cur tag;
    cur.pos <- cur.pos + tag
  end
  else if tag = 9 then ignore (get_uvarint cur)
  else raise (Corrupt "bad compact meta tag")

let check_table_shape name columns =
  if String.length name > max_name_bytes then
    raise (Corrupt "table name over bound");
  if List.length columns > max_columns then
    raise (Corrupt "too many columns")

(* Parse a snapshot payload body (after 'S') or a v1 body (after
   magic); [v1] rows are stored newest-first. *)
let parse_tables cur ~v1 =
  let n_tables = get_u32 cur in
  if n_tables > max_tables then raise (Corrupt "too many tables");
  let tables =
    List.init n_tables (fun _ ->
        let name = get_str cur in
        let n_cols = get_u32 cur in
        let columns = List.init n_cols (fun _ -> get_str cur) in
        check_table_shape name columns;
        let n_rows = get_u32 cur in
        if n_rows > max_rows then raise (Corrupt "too many rows");
        let rows = List.init n_rows (fun _ -> get_row cur n_cols) in
        make_table name columns
          (if v1 then rows else List.rev rows) n_rows None)
  in
  let names = List.map (fun t -> t.name) tables in
  if List.length (List.sort_uniq String.compare names) <> List.length names
  then raise (Corrupt "duplicate table");
  tables

let deserialize_v1 data =
  let len = String.length data in
  if len < String.length magic_v1 + 16 then
    raise (Corrupt "file too short");
  let body = String.sub data 0 (len - 16) in
  let checksum = String.sub data (len - 16) 16 in
  if Digest.string body <> checksum then
    raise (Corrupt "checksum mismatch");
  let cur = { data = body; pos = String.length magic_v1 } in
  let tables = parse_tables cur ~v1:true in
  if cur.pos <> String.length body then raise (Corrupt "trailing bytes");
  let db = open_db () in
  db.tables <- tables;
  db.schema_version <- 0;
  db.base_format <- 1;
  db

(* Phase 27 keyed-batch replay lives with the keyed update
   implementation below (it needs the index machinery);
   [apply_op] calls it through this hook.  [Some row] =
   update, [None] = delete. *)
let keyed_batch_replay_hook :
    (db ->
     string ->
     string ->
     (cell * cell list option) list ->
     (unit, classified_error) result)
    ref =
  ref
    (fun _ _ _ _ ->
      Error (classified Other_error "keyed batch replay not installed"))

(* Replay one log op without journaling; impossible ops are
   corruption, not silently skipped.  Returns the number of
   journal ops applied (an 'A' batch frame counts its
   sub-ops, keeping journal_stats / compaction accounting
   in op units as before phase 36). *)
let rec apply_op db payload =
  if payload = "" then raise (Corrupt "empty log record");
  if payload.[0] = 'A' then begin
    let cur = { data = payload; pos = 1 } in
    let n = get_u32 cur in
    if n < 2 || n > String.length payload then
      raise (Corrupt "batch frame op count out of range");
    let applied = ref 0 in
    for _ = 1 to n do
      let len = get_u32 cur in
      need cur len;
      let sub = String.sub payload cur.pos len in
      cur.pos <- cur.pos + len;
      if sub = "" || sub.[0] = 'A' then
        raise (Corrupt "nested or empty batch sub-record");
      applied := !applied + apply_op db sub
    done;
    if cur.pos <> String.length payload then
      raise (Corrupt "trailing bytes in batch frame");
    !applied
  end
  else apply_single_op db payload

and apply_single_op db payload =
  let cur = { data = payload; pos = 1 } in
  let table name =
    match find_table db name with
    | Some t -> t
    | None -> raise (Corrupt ("log op on unknown table: " ^ name))
  in
  let row_of t =
    let n = get_u32 cur in
    if n <> List.length t.columns then
      raise (Corrupt "log row column count mismatch");
    get_row cur n
  in
  (match payload.[0] with
   | 'C' ->
       let name = get_str cur in
       let n_cols = get_u32 cur in
       let columns = List.init n_cols (fun _ -> get_str cur) in
       check_table_shape name columns;
       if find_table db name <> None then
         raise (Corrupt ("log creates existing table: " ^ name));
       if List.length db.tables >= max_tables then
         raise (Corrupt "too many tables");
       db.tables <- db.tables @ [ make_table name columns [] 0 None ]
   | 'K' ->
       let name = get_str cur in
       let column = get_str cur in
       let t = table name in
       if column_index t.columns column = None then
         raise (Corrupt ("log index on unknown column: " ^ name));
       if
         not
           (List.exists
              (fun ki -> ki.ki_table = name && ki.ki_column = column)
              db.indexes)
       then
         db.indexes <-
           db.indexes
           @ [ { ki_table = name; ki_column = column;
                 ki_snap = None; ki_cache = None; ki_sorted = None;
                 ki_cache_streamed_bytes = 0 } ]
   | 'I' ->
       let t = table (get_str cur) in
       let row = row_of t in
       if t.row_count >= max_rows then raise (Corrupt "too many rows");
       (* phase 27: replay into the overlay, no materialize *)
       (match t.snap with
        | Some _ -> t.ov_inserted <- row :: t.ov_inserted
        | None ->
            invalidate_indexes db t.name;
            t.snap_stale <- true;
            (* phase 142: replayed append keeps the base
               layout as a prefix, as live insert does *)
            t.rows <- row :: t.rows);
       t.row_count <- t.row_count + 1;
       index_note_insert db t row
   | 'D' ->
       let t = table (get_str cur) in
       (* Phase 85: pass the materialize classification
          through; re-raising its message as [Corrupt]
          double-prefixed corrupt messages and
          misclassified io/other as corrupt on load. *)
       (match materialize_classified t with
        | Ok () -> ()
        | Error e -> raise (Classified_error e));
       invalidate_indexes db t.name;
       t.base_layout <- None;
       let row = row_of t in
       let rec drop = function
         | [] -> raise (Corrupt "log deletes missing row")
         | r :: rest -> if r = row then rest else r :: drop rest
       in
       t.rows <- drop t.rows;
       t.row_count <- t.row_count - 1
   | 'R' ->
       let t = table (get_str cur) in
       (match materialize_classified t with
        | Ok () -> ()
        | Error e -> raise (Classified_error e));
       invalidate_indexes db t.name;
       t.base_layout <- None;
       let old_row = row_of t in
       let new_row = row_of t in
       let rec swap = function
         | [] -> raise (Corrupt "log replaces missing row")
         | r :: rest -> if r = old_row then new_row :: rest else r :: swap rest
       in
       t.rows <- swap t.rows
   | 'B' ->
       let name = get_str cur in
       let key_column = get_str cur in
       let t = table name in
       let n = get_u32 cur in
       if n > max_rows then raise (Corrupt "keyed batch over row bound");
       let entries =
         List.init n (fun _ ->
             let key = get_cell cur in
             let row = row_of t in
             (key, Some row))
       in
       (* phase 86: pass the keyed classification through,
          as phase 85 did for materialize: no double
          "corrupt db file:" prefix, io/other not
          misreported as corrupt *)
       (match !keyed_batch_replay_hook db name key_column entries with
        | Ok () -> ()
        | Error e -> raise (Classified_error e))
   | 'E' ->
       let name = get_str cur in
       let key_column = get_str cur in
       let _t = table name in
       let n = get_u32 cur in
       if n > max_rows then raise (Corrupt "keyed batch over row bound");
       let entries =
         List.init n (fun _ -> (get_cell cur, None))
       in
       (* phase 86: pass the keyed classification through,
          as phase 85 did for materialize: no double
          "corrupt db file:" prefix, io/other not
          misreported as corrupt *)
       (match !keyed_batch_replay_hook db name key_column entries with
        | Ok () -> ()
        | Error e -> raise (Classified_error e))
   | _ -> raise (Corrupt "bad log record type"));
  if cur.pos <> String.length payload then
    raise (Corrupt "trailing bytes in log record");
  1

let deserialize_v2 data path =
  let len = String.length data in
  let db = open_db () in
  let pos = ref (String.length magic) in
  let snapshot_len = ref 0 in
  let torn = ref false in
  let first = ref true in
  let seen_header = ref false in
  db.schema_version <- 0;
  let u32_at p =
    (Char.code data.[p] lsl 24)
    lor (Char.code data.[p + 1] lsl 16)
    lor (Char.code data.[p + 2] lsl 8)
    lor Char.code data.[p + 3]
  in
  while (not !torn) && !pos < len do
    if len - !pos < 4 then torn := true
    else begin
      let n = u32_at !pos in
      if n < 1 || n > max_record_bytes then
        raise
          (Corrupt
             (if !first then "log record length out of range"
              else
                Printf.sprintf
                  "log record length out of range at journal \
                   offset %d (file size %d); tail garbage is \
                   not auto-dropped, file left untouched"
                  !pos len));
      if len - !pos < 4 + n + 16 then torn := true
      else begin
        let payload = String.sub data (!pos + 4) n in
        let checksum = String.sub data (!pos + 4 + n) 16 in
        if Digest.string payload <> checksum then
          raise
            (Corrupt
               (if !first then "log record checksum mismatch"
                else
                  Printf.sprintf
                    "log record checksum mismatch at journal \
                     offset %d (file size %d); tail garbage \
                     is not auto-dropped, file left untouched"
                    !pos len));
        if !first && payload.[0] = 'H' && not !seen_header then begin
          let cur = { data = payload; pos = 1 } in
          let version = get_u32 cur in
          if cur.pos <> String.length payload then
            raise (Corrupt "trailing bytes in header");
          if version > current_schema_version then
            raise
              (Unsupported
                 ("duck schema version " ^ string_of_int version
                  ^ " is newer than this build supports (up to "
                  ^ string_of_int current_schema_version
                  ^ "); file left untouched"));
          db.schema_version <- version;
          seen_header := true
        end
        else if !first then begin
          if payload.[0] <> 'S' then
            raise (Corrupt "first log record is not a snapshot");
          let cur = { data = payload; pos = 1 } in
          db.tables <- parse_tables cur ~v1:false;
          if cur.pos <> String.length payload then
            raise (Corrupt "trailing bytes in snapshot");
          snapshot_len := !pos + 4 + n + 16;
          first := false
        end
        else begin
          db.journal_base_frames <-
            db.journal_base_frames + apply_op db payload;
          db.journal_base_real_frames <-
            db.journal_base_real_frames + 1
        end;
        pos := !pos + 4 + n + 16
      end
    end
  done;
  if !first then raise (Corrupt "missing snapshot record");
  db.base_path <- Some path;
  db.base_len <- !pos;
  db.base_ino <- stat_ino path;
  db.snapshot_len <- !snapshot_len;
  db.base_torn <- !torn;
  db.base_torn_bytes <- (if !torn then len - !pos else 0);
  db.base_format <- 2;
  db


(* ---- DUCKDB3 read side: lazy load, materialize, indexes ---- *)

let read_exact_at fd offset len =
  ignore (Unix.lseek fd offset Unix.SEEK_SET);
  let buf = Bytes.create len in
  let rec go got =
    if got < len then begin
      let n = Unix.read fd buf got (len - got) in
      if n = 0 then raise (Corrupt "truncated");
      go (got + n)
    end
  in
  go 0;
  Bytes.unsafe_to_string buf

let u32_of_string data p =
  (Char.code data.[p] lsl 24)
  lor (Char.code data.[p + 1] lsl 16)
  lor (Char.code data.[p + 2] lsl 8)
  lor Char.code data.[p + 3]

(* Read and checksum-verify the frame at [offset] whose
   payload length the directory recorded.  [format] 3 is
   the 16-byte MD5 trailer, 4 the phase-34 8-byte lane64. *)
let read_frame_at format fd offset payload_len =
  if payload_len < 1 || payload_len > max_record_bytes then
    raise (Corrupt "frame length out of range");
  let trailer = frame_trailer_len format in
  let raw = read_exact_at fd offset (4 + payload_len + trailer) in
  if u32_of_string raw 0 <> payload_len then
    raise (Corrupt "frame length mismatch");
  let payload = String.sub raw 4 payload_len in
  let checksum_ok =
    if format >= 4 then
      lane64_sub payload 0 payload_len
      = String.get_int64_be raw (4 + payload_len)
    else
      Digest.string payload = String.sub raw (4 + payload_len) 16
  in
  if not checksum_ok then
    raise (Corrupt "frame checksum mismatch");
  payload

(* Phase 147: the old directory frame is never
   materialized.  It is verified, parsed for its index
   entries and diffed against through this bounded
   buffer, however large the packed chunk tables make
   it; the frame string and the payload copy the reuse
   check used to parse (two directory-sized
   allocations, the frame retained for the whole
   compaction) are gone. *)
let dir_stream_chunk = 16384

(* Streaming checksum-verify of a DUCKDB7 frame: same
   checks and messages as [read_frame_at] at format 7,
   but the payload is fed to the incremental lane64 in
   bounded chunks and only its first nine bytes ('G'
   plus the snapshot end, for the directory frame) are
   returned.  Phase 147 introduced it for the old
   directory frame; phase 151 routes every old-frame
   verification in a preserving compaction through it.
   [on_payload] sees each payload chunk as
   (payload-relative position, chunk, offset, length)
   before the buffer is reused, so it must consume or
   copy the bytes, never retain the chunk string. *)
let stream_verify_frame_gen fd offset payload_len on_payload =
  if payload_len < 1 || payload_len > max_record_bytes then
    raise (Corrupt "frame length out of range");
  if u32_of_string (read_exact_at fd offset 4) 0 <> payload_len
  then raise (Corrupt "frame length mismatch");
  let lane = lane64_stream_create payload_len in
  let buf = Bytes.create (min dir_stream_chunk payload_len) in
  let head = Bytes.create (min 9 payload_len) in
  let head_len = ref 0 in
  ignore (Unix.lseek fd (offset + 4) Unix.SEEK_SET);
  let remaining = ref payload_len in
  let pos = ref 0 in
  while !remaining > 0 do
    let want = min (Bytes.length buf) !remaining in
    let n = Unix.read fd buf 0 want in
    if n = 0 then raise (Corrupt "truncated");
    if !head_len < Bytes.length head then begin
      let take = min (Bytes.length head - !head_len) n in
      Bytes.blit buf 0 head !head_len take;
      head_len := !head_len + take
    end;
    (* the feed and [on_payload] consume the chunk
       before the next read mutates [buf] *)
    lane64_stream_feed lane (Bytes.unsafe_to_string buf) 0 n;
    on_payload !pos (Bytes.unsafe_to_string buf) 0 n;
    pos := !pos + n;
    remaining := !remaining - n
  done;
  let trailer = read_exact_at fd (offset + 4 + payload_len) 8 in
  if lane64_stream_finish lane <> trailer then
    raise (Corrupt "frame checksum mismatch");
  Bytes.unsafe_to_string head

let stream_verify_frame fd offset payload_len =
  stream_verify_frame_gen fd offset payload_len
    (fun _ _ _ _ -> ())

(* Phase 151: copy a verified frame range to the temp
   file through the same bounded buffer (the
   frame-copy fallback of a preserving compaction;
   the kernel copy normally places these bytes).
   Verification ran first, exactly as the whole-frame
   read it replaces, so a corrupt frame still fails
   before any of its bytes are written. *)
let stream_copy_frame fd offset payload_len dest dest_offset =
  let total = 4 + payload_len + 8 in
  let buf = Bytes.create (min dir_stream_chunk total) in
  ignore (Unix.lseek fd offset Unix.SEEK_SET);
  ignore (Unix.lseek dest dest_offset Unix.SEEK_SET);
  let remaining = ref total in
  while !remaining > 0 do
    let want = min (Bytes.length buf) !remaining in
    let n = Unix.read fd buf 0 want in
    if n = 0 then raise (Corrupt "truncated");
    let written = ref 0 in
    while !written < n do
      let w = Unix.write dest buf !written (n - !written) in
      if w = 0 then raise Short_write;
      written := !written + w
    done;
    remaining := !remaining - n
  done

(* Phase 151: verify a prefix segment frame streamed
   while filling per-row lane64 checksums from the
   passing chunks.  [spans] are (payload-relative
   offset, length, destination index) in offset
   order, disjoint row bytes inside the payload; a
   span inside one chunk lane64s in place, a span
   crossing chunks feeds its own incremental lane64
   (whose finish bytes are the same big-endian value
   [lane64_sub] returned from the whole string). *)
let stream_frame_checksums fd offset payload_len spans checksums =
  let idx = ref 0 in
  let pending = ref None in
  let on_payload pos s off n =
    let rec consume () =
      if !idx < Array.length spans then begin
        let rel, len, dest = spans.(!idx) in
        let stop = rel + len in
        if stop <= pos + n && rel < pos + n then begin
          let lo = max rel pos in
          if lo = rel then
            Bytes.set_int64_be checksums (8 * dest)
              (lane64_sub s (off + lo - pos) len)
          else begin
            let lane =
              match !pending with
              | Some lane -> lane
              | None ->
                  let lane = lane64_stream_create len in
                  pending := Some lane;
                  lane
            in
            lane64_stream_feed lane s (off + lo - pos)
              (stop - lo);
            Bytes.set_int64_be checksums (8 * dest)
              (String.get_int64_be
                 (lane64_stream_finish lane) 0);
            pending := None
          end;
          incr idx;
          consume ()
        end
        else if rel < pos + n then begin
          (* span starts in this chunk, ends past it *)
          let lo = max rel pos in
          let lane =
            match !pending with
            | Some lane -> lane
            | None ->
                let lane = lane64_stream_create len in
                pending := Some lane;
                lane
          in
          lane64_stream_feed lane s (off + lo - pos)
            (pos + n - lo)
        end
      end
    in
    consume ()
  in
  ignore
    (stream_verify_frame_gen fd offset payload_len on_payload)

(* Phase 147: parse the directory's index entries (the
   phase-143 merge table) in a second bounded-buffer
   pass over the already verified frame, seeking over
   the chunk tables instead of holding them.  Field
   order, bounds and overflow checks mirror the cursor
   parse it replaces; a directory that does not parse
   cleanly simply offers no merge entries, exactly as
   before, and reuse decisions are unchanged. *)
let stream_directory_index_frames fd dir_offset payload_len
    frame_inside =
  let index_frames = Hashtbl.create 16 in
  (try
     let payload_start = dir_offset + 4 in
     let buf = Bytes.create dir_stream_chunk in
     let buf_pos = ref 0 in
     let buf_len = ref 0 in
     let cur = ref 0 in
     ignore (Unix.lseek fd payload_start Unix.SEEK_SET);
     let refill () =
       let remaining = payload_len - !cur in
       if remaining <= 0 then raise (Corrupt "truncated");
       let want = min dir_stream_chunk remaining in
       let rec go got =
         if got < want then begin
           let n = Unix.read fd buf got (want - got) in
           if n = 0 then raise (Corrupt "truncated");
           go (got + n)
         end
       in
       go 0;
       buf_pos := 0;
       buf_len := want
     in
     let byte () =
       if !buf_pos >= !buf_len then refill ();
       let b = Bytes.get buf !buf_pos in
       incr buf_pos;
       incr cur;
       b
     in
     let u32 () =
       let v = ref 0 in
       for _ = 1 to 4 do
         v := (!v lsl 8) lor Char.code (byte ())
       done;
       if !v < 0 then raise (Corrupt "length overflow");
       !v
     in
     let u64 () =
       let hi = u32 () in
       let lo = u32 () in
       if hi > 0x1fffff then raise (Corrupt "offset overflow");
       (hi lsl 32) lor lo
     in
     let skip n =
       if n < 0 || !cur + n > payload_len then
         raise (Corrupt "truncated");
       let buffered = !buf_len - !buf_pos in
       if n <= buffered then begin
         buf_pos := !buf_pos + n;
         cur := !cur + n
       end
       else begin
         cur := !cur + n;
         buf_pos := 0;
         buf_len := 0;
         ignore
           (Unix.lseek fd (payload_start + !cur) Unix.SEEK_SET)
       end
     in
     let str () =
       let n = u32 () in
       if !cur + n > payload_len then
         raise (Corrupt "truncated");
       let out = Bytes.create n in
       let got = ref 0 in
       while !got < n do
         if !buf_pos >= !buf_len then refill ();
         let take = min (!buf_len - !buf_pos) (n - !got) in
         Bytes.blit buf !buf_pos out !got take;
         buf_pos := !buf_pos + take;
         cur := !cur + take;
         got := !got + take
       done;
       Bytes.unsafe_to_string out
     in
     skip 9;
     let n_tables = u32 () in
     for _ = 1 to n_tables do
       ignore (str ());
       let n_cols = u32 () in
       for _ = 1 to n_cols do
         ignore (str ())
       done;
       ignore (u32 ());
       let n_segments = u32 () in
       for _ = 1 to n_segments do
         ignore (u64 ());
         ignore (u32 ());
         ignore (u32 ());
         let n_chunks = u32 () in
         skip (n_chunks * 8)
       done
     done;
     let n_indexes = u32 () in
     for _ = 1 to n_indexes do
       let table = str () in
       let column = str () in
       let offset = u64 () in
       let len = u32 () in
       if frame_inside offset len then
         Hashtbl.replace index_frames (table, column)
           (offset, len)
     done;
     if !cur <> payload_len then Hashtbl.clear index_frames
   with Corrupt _ -> Hashtbl.clear index_frames);
  index_frames

(* Parse a segment payload into rows (insertion order) with
   their payload-relative spans.  Phase 153: the
   MD5-trailer format's whole-payload parse; lane64
   formats stream through [parse_segment_streamed]
   below, whose checks and messages mirror this one. *)
let parse_segment payload n_cols expected_rows =
  if payload = "" || (payload.[0] <> 'T' && payload.[0] <> 'S')
  then raise (Corrupt "bad segment record type");
  let compact = payload.[0] = 'S' in
  let cur = { data = payload; pos = 1 } in
  let n = get_u32 cur in
  if n <> expected_rows then raise (Corrupt "segment row count mismatch");
  let rows = ref [] in
  let spans = ref [] in
  for _ = 1 to n do
    let len =
      if compact then begin
        let v = get_uvarint cur in
        if v < 0L || v > Int64.of_int max_record_bytes then
          raise (Corrupt "segment row length out of range");
        Int64.to_int v
      end
      else get_u32 cur
    in
    let start = cur.pos in
    need cur len;
    let row =
      if compact then
        List.init n_cols (fun _ -> get_cell_compact cur)
      else get_row cur n_cols
    in
    if cur.pos <> start + len then
      raise (Corrupt "segment row length mismatch");
    rows := row :: !rows;
    spans := (start, len) :: !spans
  done;
  if cur.pos <> String.length payload then
    raise (Corrupt "trailing bytes in segment");
  (List.rev !rows, List.rev !spans)

(* Phase 153: parse one lane64 segment frame streamed.
   The frame is checksum-verified through the bounded
   buffer first -- a corrupt segment fails before any
   row is decoded, exactly as the whole-frame
   [read_frame_at] it replaces -- then the rows are
   decoded straight from the file through a bounded
   16 KiB buffer, so neither the raw frame string nor
   the payload copy is allocated; the cell strings are
   the rows being materialized anyway.  Bounds, check
   order and messages mirror [parse_segment] and the
   cursor cell decoders it uses. *)
let parse_segment_streamed fd offset payload_len n_cols
    expected_rows =
  let head = stream_verify_frame fd offset payload_len in
  if head = "" || (head.[0] <> 'T' && head.[0] <> 'S') then
    raise (Corrupt "bad segment record type");
  let compact = head.[0] = 'S' in
  let payload_start = offset + 4 in
  let buf = Bytes.create dir_stream_chunk in
  let buf_pos = ref 0 in
  let buf_len = ref 0 in
  let cur = ref 0 in
  let need n =
    if n < 0 || !cur + n > payload_len then
      raise (Corrupt "truncated")
  in
  let refill () =
    let remaining = payload_len - !cur in
    if remaining <= 0 then raise (Corrupt "truncated");
    let want = min dir_stream_chunk remaining in
    ignore (Unix.lseek fd (payload_start + !cur) Unix.SEEK_SET);
    let rec go got =
      if got < want then begin
        let n = Unix.read fd buf got (want - got) in
        if n = 0 then raise (Corrupt "truncated");
        go (got + n)
      end
    in
    go 0;
    buf_pos := 0;
    buf_len := want
  in
  let byte () =
    need 1;
    if !buf_pos >= !buf_len then refill ();
    let b = Bytes.get buf !buf_pos in
    incr buf_pos;
    incr cur;
    b
  in
  let bytes_exact n =
    need n;
    let out = Bytes.create n in
    let got = ref 0 in
    while !got < n do
      if !buf_pos >= !buf_len then refill ();
      let take = min (!buf_len - !buf_pos) (n - !got) in
      Bytes.blit buf !buf_pos out !got take;
      buf_pos := !buf_pos + take;
      cur := !cur + take;
      got := !got + take
    done;
    Bytes.unsafe_to_string out
  in
  let u32 () =
    need 4;
    let v = ref 0 in
    for _ = 1 to 4 do
      v := (!v lsl 8) lor Char.code (byte ())
    done;
    if !v < 0 then raise (Corrupt "length overflow");
    !v
  in
  let uvarint () =
    let rec go shift acc =
      need 1;
      let b = Char.code (byte ()) in
      if shift > 63 || (shift = 63 && b > 1) then
        raise (Corrupt "varint overflow");
      let acc =
        Int64.logor acc
          (Int64.shift_left (Int64.of_int (b land 0x7f)) shift)
      in
      if b land 0x80 = 0 then acc else go (shift + 7) acc
    in
    go 0 0L
  in
  let cell_plain () =
    need 1;
    match byte () with
    | '\000' -> Null
    | '\001' ->
        need 8;
        let acc = ref 0L in
        for _ = 1 to 8 do
          acc :=
            Int64.logor (Int64.shift_left !acc 8)
              (Int64.of_int (Char.code (byte ())))
        done;
        Int !acc
    | '\002' ->
        let n = u32 () in
        need n;
        let s = bytes_exact n in
        if String.length s > max_cell_bytes then
          raise (Corrupt "cell over bound");
        Text s
    | _ -> raise (Corrupt "bad cell tag")
  in
  let cell_compact () =
    need 1;
    let tag = Char.code (byte ()) in
    if tag = 0 then Null
    else if tag >= 1 && tag <= 8 then begin
      need tag;
      if tag <= 7 then begin
        let acc = ref 0 in
        let first = ref 0 in
        for k = 0 to tag - 1 do
          let b = Char.code (byte ()) in
          if k = 0 then first := b;
          acc := (!acc lsl 8) lor b
        done;
        let v =
          if !first >= 128 then !acc - (1 lsl (8 * tag))
          else !acc
        in
        Int (Int64.of_int v)
      end
      else begin
        let acc = ref 0L in
        for _ = 1 to 8 do
          acc :=
            Int64.logor (Int64.shift_left !acc 8)
              (Int64.of_int (Char.code (byte ())))
        done;
        Int !acc
      end
    end
    else if tag = 9 then begin
      let n = uvarint () in
      if n < 0L || n > Int64.of_int max_cell_bytes then
        raise (Corrupt "cell over bound");
      let n = Int64.to_int n in
      need n;
      Text (bytes_exact n)
    end
    else if tag >= 16 then begin
      let n = tag - 16 in
      need n;
      Text (bytes_exact n)
    end
    else raise (Corrupt "bad compact cell tag")
  in
  ignore (byte ());
  let n = u32 () in
  if n <> expected_rows then
    raise (Corrupt "segment row count mismatch");
  let rows = ref [] in
  let spans = ref [] in
  for _ = 1 to n do
    let len =
      if compact then begin
        let v = uvarint () in
        if v < 0L || v > Int64.of_int max_record_bytes then
          raise (Corrupt "segment row length out of range");
        Int64.to_int v
      end
      else u32 ()
    in
    let start = !cur in
    need len;
    let row =
      List.init n_cols (fun _ ->
          if compact then cell_compact () else cell_plain ())
    in
    if !cur <> start + len then
      raise (Corrupt "segment row length mismatch");
    rows := row :: !rows;
    spans := (start, len) :: !spans
  done;
  if !cur <> payload_len then
    raise (Corrupt "trailing bytes in segment");
  (List.rev !rows, List.rev !spans)

let materialize_impl t =
  match t.snap with
  | None -> Ok ()
  | Some st -> (
      try
        let fd = Unix.openfile st.st_path [ Unix.O_RDONLY ] 0 in
        (match st.st_ino with
         | Some ino ->
             let found = (Unix.fstat fd).Unix.st_ino in
             if found <> ino then begin
               Unix.close fd;
               raise
                 (Classified_error
                    (classified Other_error
                       (Printf.sprintf
                          "base file replaced under us                            (expected inode %d, found %d);                            reload and retry"
                          ino found)))
             end
         | None -> ());
        Fun.protect
          ~finally:(fun () -> Unix.close fd)
          (fun () ->
            let all = ref [] in
            Array.iteri
              (fun i seg ->
                let rows, spans =
                  match st.st_cache.(i) with
                  | Some cached -> cached
                  | None ->
                      (* phase 153: lane64 segment frames
                         verify and parse streamed; the
                         MD5-trailer format keeps the
                         whole-frame read, uncounted *)
                      let parsed, streamed_bytes =
                        if st.st_format >= 4 then
                          ( parse_segment_streamed fd
                              seg.seg_offset seg.seg_len
                              (List.length t.columns)
                              seg.seg_rows,
                            seg.seg_len )
                        else begin
                          let payload =
                            read_frame_at st.st_format fd
                              seg.seg_offset seg.seg_len
                          in
                          ( parse_segment payload
                              (List.length t.columns)
                              seg.seg_rows,
                            0 )
                        end
                      in
                      t.materialize_streamed_bytes <-
                        t.materialize_streamed_bytes
                        + streamed_bytes;
                      st.st_cache.(i) <- Some parsed;
                      parsed
                in
                (* phase 27: fold the overlay by row offset *)
                let folded =
                  List.filter_map
                    (fun (row, (start, _len)) ->
                      let offset = seg.seg_offset + 4 + start in
                      match Hashtbl.find_opt t.ov_replaced offset with
                      | Some replacement -> replacement
                      | None -> Some row)
                    (List.combine rows spans)
                in
                all := folded :: !all)
              st.st_segments;
            let rows =
              List.concat (List.rev !all) @ List.rev t.ov_inserted
            in
            if List.length rows <> t.row_count then
              raise (Corrupt "table row count mismatch");
            (* phase 137: an unchanged materialization
               keeps the snapshot layout (cache stripped)
               so compaction can reuse the frames.
               Phase 142: an insert-only overlay keeps it
               too -- the snapshot rows are still a
               prefix of the folded rows; a replaced or
               deleted snapshot row breaks the prefix,
               so no layout is kept then *)
            t.base_layout <-
              (if Hashtbl.length t.ov_replaced > 0 then None
               else Some { st with st_cache = [||] });
            if overlay_nonempty t then t.snap_stale <- true;
            Hashtbl.clear t.ov_replaced;
            t.ov_inserted <- [];
            t.rows <- List.rev rows;
            t.snap <- None;
            Ok ())
      with
      | Classified_error e -> Error e
      | Corrupt msg ->
          Error (classified Corrupt_file ("corrupt db file: " ^ msg))
      | Unix.Unix_error (e, _, _) ->
          Error
            (classified Io_error ("load: " ^ Unix.error_message e)))

let () = materialize_hook := materialize_impl

(* Phase 152: replay one journal batch ('A') frame
   streamed.  The frame is checksum-verified through
   the bounded buffer first -- a corrupt batch applies
   nothing, exactly as the whole-frame [read_frame_at]
   it replaces -- then each sub-op is read straight
   from the file and applied, so neither the raw frame
   string nor the payload copy nor a [String.sub] copy
   of every sub-op is allocated; the one sub-op string
   in hand is the op being applied anyway.  Batch
   structure checks and messages mirror [apply_op]'s
   'A' arm; [verify_error] wraps a verification
   failure the way the caller wraps [read_frame_at]'s,
   while structure and apply failures stay unwrapped,
   as before.  Returns the sub-op count. *)
let replay_batch_frame_streamed db fd offset payload_len
    verify_error =
  let head =
    try stream_verify_frame fd offset payload_len
    with Corrupt msg -> raise (Corrupt (verify_error msg))
  in
  (* [head] holds the first bytes of the payload; the
     caller routed here on a leading 'A' with at least
     the op count present, and the checksum just
     proved those bytes are the frame's own *)
  let n = u32_of_string head 1 in
  if n < 0 then raise (Corrupt "length overflow");
  if n < 2 || n > payload_len then
    raise (Corrupt "batch frame op count out of range");
  let pos = ref 5 in
  let applied = ref 0 in
  for _ = 1 to n do
    if !pos + 4 > payload_len then raise (Corrupt "truncated");
    let len =
      u32_of_string (read_exact_at fd (offset + 4 + !pos) 4) 0
    in
    if len < 0 then raise (Corrupt "length overflow");
    pos := !pos + 4;
    if !pos + len > payload_len then raise (Corrupt "truncated");
    let sub = read_exact_at fd (offset + 4 + !pos) len in
    pos := !pos + len;
    if sub = "" || sub.[0] = 'A' then
      raise (Corrupt "nested or empty batch sub-record");
    applied := !applied + apply_op db sub
  done;
  if !pos <> payload_len then
    raise (Corrupt "trailing bytes in batch frame");
  db.load_journal_streamed_bytes <-
    db.load_journal_streamed_bytes + payload_len;
  !applied

(* Phase 156: replay one journal single-op frame
   streamed.  The frame is checksum-verified through
   the bounded buffer first -- a corrupt frame applies
   nothing, exactly as the whole-frame [read_frame_at]
   it replaces -- then the op is decoded and applied
   straight from the file through the same bounded
   buffer, so neither the raw frame string nor the
   payload copy is allocated; the cell strings are the
   rows being applied anyway.  This covers the bare
   'C'/'K'/'I'/'D'/'R' ops and the keyed 'B'/'E'
   batches, whose payload is bounded only by the
   journal cap.  Decode checks, check order, mutation
   order and messages mirror [apply_single_op] and the
   cursor decoders it uses; [verify_error] wraps a
   verification failure the way the caller wraps
   [read_frame_at]'s, while decode and apply failures
   stay unwrapped, as before.  Returns 1. *)
let replay_single_frame_streamed db fd offset payload_len
    verify_error =
  let head =
    try stream_verify_frame fd offset payload_len
    with Corrupt msg -> raise (Corrupt (verify_error msg))
  in
  (* [head] holds the first bytes of the payload and
     the checksum just proved them the frame's own;
     the caller routed here on a leading byte that is
     not a batch 'A' *)
  let payload_start = offset + 4 in
  let buf = Bytes.create dir_stream_chunk in
  let buf_pos = ref 0 in
  let buf_len = ref 0 in
  let cur = ref 0 in
  let need n =
    if n < 0 || !cur + n > payload_len then
      raise (Corrupt "truncated")
  in
  let refill () =
    let remaining = payload_len - !cur in
    if remaining <= 0 then raise (Corrupt "truncated");
    let want = min dir_stream_chunk remaining in
    ignore (Unix.lseek fd (payload_start + !cur) Unix.SEEK_SET);
    let rec go got =
      if got < want then begin
        let n = Unix.read fd buf got (want - got) in
        if n = 0 then raise (Corrupt "truncated");
        go (got + n)
      end
    in
    go 0;
    buf_pos := 0;
    buf_len := want
  in
  let byte () =
    need 1;
    if !buf_pos >= !buf_len then refill ();
    let b = Bytes.get buf !buf_pos in
    incr buf_pos;
    incr cur;
    b
  in
  let bytes_exact n =
    need n;
    let out = Bytes.create n in
    let got = ref 0 in
    while !got < n do
      if !buf_pos >= !buf_len then refill ();
      let take = min (!buf_len - !buf_pos) (n - !got) in
      Bytes.blit buf !buf_pos out !got take;
      buf_pos := !buf_pos + take;
      cur := !cur + take;
      got := !got + take
    done;
    Bytes.unsafe_to_string out
  in
  let u32 () =
    need 4;
    let v = ref 0 in
    for _ = 1 to 4 do
      v := (!v lsl 8) lor Char.code (byte ())
    done;
    if !v < 0 then raise (Corrupt "length overflow");
    !v
  in
  let str () =
    let n = u32 () in
    need n;
    bytes_exact n
  in
  let cell () =
    need 1;
    match byte () with
    | '\000' -> Null
    | '\001' ->
        need 8;
        let acc = ref 0L in
        for _ = 1 to 8 do
          acc :=
            Int64.logor (Int64.shift_left !acc 8)
              (Int64.of_int (Char.code (byte ())))
        done;
        Int !acc
    | '\002' ->
        let s = str () in
        if String.length s > max_cell_bytes then
          raise (Corrupt "cell over bound");
        Text s
    | _ -> raise (Corrupt "bad cell tag")
  in
  let table name =
    match find_table db name with
    | Some t -> t
    | None -> raise (Corrupt ("log op on unknown table: " ^ name))
  in
  let row_of t =
    let n = u32 () in
    if n <> List.length t.columns then
      raise (Corrupt "log row column count mismatch");
    List.init n (fun _ -> cell ())
  in
  ignore (byte ());
  (match head.[0] with
   | 'C' ->
       let name = str () in
       let n_cols = u32 () in
       let columns = List.init n_cols (fun _ -> str ()) in
       check_table_shape name columns;
       if find_table db name <> None then
         raise (Corrupt ("log creates existing table: " ^ name));
       if List.length db.tables >= max_tables then
         raise (Corrupt "too many tables");
       db.tables <- db.tables @ [ make_table name columns [] 0 None ]
   | 'K' ->
       let name = str () in
       let column = str () in
       let t = table name in
       if column_index t.columns column = None then
         raise (Corrupt ("log index on unknown column: " ^ name));
       if
         not
           (List.exists
              (fun ki -> ki.ki_table = name && ki.ki_column = column)
              db.indexes)
       then
         db.indexes <-
           db.indexes
           @ [ { ki_table = name; ki_column = column;
                 ki_snap = None; ki_cache = None; ki_sorted = None;
                 ki_cache_streamed_bytes = 0 } ]
   | 'I' ->
       let t = table (str ()) in
       let row = row_of t in
       if t.row_count >= max_rows then raise (Corrupt "too many rows");
       (match t.snap with
        | Some _ -> t.ov_inserted <- row :: t.ov_inserted
        | None ->
            invalidate_indexes db t.name;
            t.snap_stale <- true;
            t.rows <- row :: t.rows);
       t.row_count <- t.row_count + 1;
       index_note_insert db t row
   | 'D' ->
       let t = table (str ()) in
       (match materialize_classified t with
        | Ok () -> ()
        | Error e -> raise (Classified_error e));
       invalidate_indexes db t.name;
       t.base_layout <- None;
       let row = row_of t in
       let rec drop = function
         | [] -> raise (Corrupt "log deletes missing row")
         | r :: rest -> if r = row then rest else r :: drop rest
       in
       t.rows <- drop t.rows;
       t.row_count <- t.row_count - 1
   | 'R' ->
       let t = table (str ()) in
       (match materialize_classified t with
        | Ok () -> ()
        | Error e -> raise (Classified_error e));
       invalidate_indexes db t.name;
       t.base_layout <- None;
       let old_row = row_of t in
       let new_row = row_of t in
       let rec swap = function
         | [] -> raise (Corrupt "log replaces missing row")
         | r :: rest -> if r = old_row then new_row :: rest else r :: swap rest
       in
       t.rows <- swap t.rows
   | 'B' ->
       let name = str () in
       let key_column = str () in
       let t = table name in
       let n = u32 () in
       if n > max_rows then raise (Corrupt "keyed batch over row bound");
       let entries =
         List.init n (fun _ ->
             let key = cell () in
             let row = row_of t in
             (key, Some row))
       in
       (match !keyed_batch_replay_hook db name key_column entries with
        | Ok () -> ()
        | Error e -> raise (Classified_error e))
   | 'E' ->
       let name = str () in
       let key_column = str () in
       let _t = table name in
       let n = u32 () in
       if n > max_rows then raise (Corrupt "keyed batch over row bound");
       let entries = List.init n (fun _ -> (cell (), None)) in
       (match !keyed_batch_replay_hook db name key_column entries with
        | Ok () -> ()
        | Error e -> raise (Classified_error e))
   | _ -> raise (Corrupt "bad log record type"));
  if !cur <> payload_len then
    raise (Corrupt "trailing bytes in log record");
  db.load_journal_streamed_bytes <-
    db.load_journal_streamed_bytes + payload_len;
  1

(* Phase 155: the whole-payload directory parse,
   kept for the MD5-trailer format; the lane64
   formats parse streamed below.  Sets [db.tables],
   [db.packed_segments] and [db.indexes]; returns
   the snapshot end. *)
let parse_directory_whole ?(tolerate_truncation = false) db
    format path file_size directory dir_end =
  let trailer = frame_trailer_len format in
  if directory = "" || directory.[0] <> 'G' then
    raise (Corrupt "missing directory record");
  let cur = { data = directory; pos = 1 } in
  let snapshot_end = get_u64 cur in
  if
    snapshot_end < dir_end
    || (snapshot_end > file_size && not tolerate_truncation)
  then
    raise (Corrupt "snapshot end out of range");
  let n_tables = get_u32 cur in
  if n_tables > max_tables then raise (Corrupt "too many tables");
  let tables =
    List.init n_tables (fun _ ->
        let name = get_str cur in
        let n_cols = get_u32 cur in
        let columns = List.init n_cols (fun _ -> get_str cur) in
        check_table_shape name columns;
        let row_count = get_u32 cur in
        if row_count > max_rows then raise (Corrupt "too many rows");
        let n_segs = get_u32 cur in
        let segments =
          Array.init n_segs (fun _ ->
              let seg_offset = get_u64 cur in
              let seg_len = get_u32 cur in
              let seg_rows = get_u32 cur in
              if
                seg_offset < dir_end
                || seg_len < 1 || seg_len > max_record_bytes
                || seg_offset + 4 + seg_len + trailer > snapshot_end
              then raise (Corrupt "segment out of range");
              (* DUCKDB6/7 chunk checksum table (phase
                 38; phase 39 sub-chunks on DUCKDB7) *)
              let seg_chunk_bytes = chunk_bytes_of_format format in
              let seg_chunks =
                if format >= 6 then begin
                  let count = get_u32 cur in
                  let expected =
                    (seg_len + seg_chunk_bytes - 1)
                    / seg_chunk_bytes
                  in
                  if count <> 0 && count <> expected then
                    raise
                      (Corrupt "segment chunk count mismatch");
                  (* phase 39: one bounds check for the
                     whole table (sub-chunk tables are
                     8x the entries; per-entry [need] made
                     directory parse the open cost) *)
                  need cur (count * 8);
                  let table =
                    String.sub cur.data cur.pos (count * 8)
                  in
                  cur.pos <- cur.pos + (count * 8);
                  table
                end
                else ""
              in
              { seg_offset; seg_len; seg_rows; seg_chunks;
                seg_chunk_bytes })
        in
        let seg_total =
          Array.fold_left (fun acc seg -> acc + seg.seg_rows) 0 segments
        in
        if seg_total <> row_count then
          raise (Corrupt "directory row count mismatch");
        make_table name columns [] row_count
          (Some
             { st_path = path; st_ino = stat_ino path;
               st_format = format;
               st_segments = segments;
               st_cache = Array.make n_segs None }))
  in
  let names = List.map (fun t -> t.name) tables in
  if List.length (List.sort_uniq String.compare names) <> List.length names
  then raise (Corrupt "duplicate table");
  db.tables <- tables;
  db.packed_segments <-
    Array.of_list
      (List.sort
         (fun a b -> compare a.seg_offset b.seg_offset)
         (List.concat_map
            (fun t ->
              match t.snap with
              | None -> []
              | Some st ->
                  Array.to_list st.st_segments
                  |> List.filter (fun seg ->
                         seg.seg_chunks <> ""))
            tables));
  let n_indexes = get_u32 cur in
  if n_indexes > max_tables * max_columns then
    raise (Corrupt "too many indexes");
  db.indexes <-
    List.init n_indexes (fun _ ->
        let ki_table = get_str cur in
        let ki_column = get_str cur in
        let offset = get_u64 cur in
        let len = get_u32 cur in
        if
          offset < dir_end || len < 1 || len > max_record_bytes
          || offset + 4 + len + trailer > snapshot_end
        then raise (Corrupt "index segment out of range");
        (match find_table db ki_table with
         | Some t when column_index t.columns ki_column <> None -> ()
         | _ -> raise (Corrupt "index on unknown table/column"));
        { ki_table; ki_column; ki_snap = Some (offset, len);
          ki_cache = None; ki_sorted = None;
          ki_cache_streamed_bytes = 0 });
  if cur.pos <> String.length directory then
    raise (Corrupt "trailing bytes in directory");
  snapshot_end

(* Phase 155: parse the snapshot directory streamed
   on a lane64 format.  The frame is checksum-
   verified through a bounded 16 KiB buffer first (a
   corrupt directory still fails before any of it
   is used, with the same messages as the
   whole-frame read), then parsed straight from the
   file through the same bounded buffer: field
   order, bounds and messages mirror
   [parse_directory_whole] and the cursor decoders
   it uses, so neither the raw frame string nor
   the payload copy is allocated.  The chunk tables
   themselves are read into the resident strings
   the directory has always kept.  Sets [db.tables],
   [db.packed_segments] and [db.indexes]; returns
   the snapshot end. *)
let parse_directory_streamed ?(tolerate_truncation = false)
    db format fd path file_size dir_offset =
  let trailer = frame_trailer_len format in
  if dir_offset + 4 > file_size then raise (Corrupt "truncated");
  let payload_len =
    u32_of_string (read_exact_at fd dir_offset 4) 0
  in
  if payload_len < 1 || payload_len > max_record_bytes then
    raise (Corrupt "log record length out of range");
  let dir_end = dir_offset + 4 + payload_len + trailer in
  if dir_end > file_size then raise (Corrupt "truncated");
  let head = stream_verify_frame fd dir_offset payload_len in
  if head = "" || head.[0] <> 'G' then
    raise (Corrupt "missing directory record");
  let payload_start = dir_offset + 4 in
  let buf = Bytes.create dir_stream_chunk in
  let buf_pos = ref 0 in
  let buf_len = ref 0 in
  let cur = ref 0 in
  let need n =
    if n < 0 || !cur + n > payload_len then
      raise (Corrupt "truncated")
  in
  let refill () =
    let remaining = payload_len - !cur in
    if remaining <= 0 then raise (Corrupt "truncated");
    let want = min dir_stream_chunk remaining in
    ignore (Unix.lseek fd (payload_start + !cur) Unix.SEEK_SET);
    let rec go got =
      if got < want then begin
        let n = Unix.read fd buf got (want - got) in
        if n = 0 then raise (Corrupt "truncated");
        go (got + n)
      end
    in
    go 0;
    buf_pos := 0;
    buf_len := want
  in
  let byte () =
    need 1;
    if !buf_pos >= !buf_len then refill ();
    let b = Bytes.get buf !buf_pos in
    incr buf_pos;
    incr cur;
    b
  in
  let bytes_exact n =
    need n;
    let out = Bytes.create n in
    let got = ref 0 in
    while !got < n do
      if !buf_pos >= !buf_len then refill ();
      let take = min (!buf_len - !buf_pos) (n - !got) in
      Bytes.blit buf !buf_pos out !got take;
      buf_pos := !buf_pos + take;
      cur := !cur + take;
      got := !got + take
    done;
    Bytes.unsafe_to_string out
  in
  let get_u32 () =
    need 4;
    let v = ref 0 in
    for _ = 1 to 4 do
      v := (!v lsl 8) lor Char.code (byte ())
    done;
    if !v < 0 then raise (Corrupt "length overflow");
    !v
  in
  let get_u64 () =
    let hi = get_u32 () in
    let lo = get_u32 () in
    if hi > 0x1fffff then raise (Corrupt "offset overflow");
    (hi lsl 32) lor lo
  in
  let get_str () =
    let n = get_u32 () in
    bytes_exact n
  in
  ignore (byte ());
  let snapshot_end = get_u64 () in
  if
    snapshot_end < dir_end
    || (snapshot_end > file_size && not tolerate_truncation)
  then
    raise (Corrupt "snapshot end out of range");
  let n_tables = get_u32 () in
  if n_tables > max_tables then raise (Corrupt "too many tables");
  let tables =
    List.init n_tables (fun _ ->
        let name = get_str () in
        let n_cols = get_u32 () in
        let columns = List.init n_cols (fun _ -> get_str ()) in
        check_table_shape name columns;
        let row_count = get_u32 () in
        if row_count > max_rows then raise (Corrupt "too many rows");
        let n_segs = get_u32 () in
        let segments =
          Array.init n_segs (fun _ ->
              let seg_offset = get_u64 () in
              let seg_len = get_u32 () in
              let seg_rows = get_u32 () in
              if
                seg_offset < dir_end
                || seg_len < 1 || seg_len > max_record_bytes
                || seg_offset + 4 + seg_len + trailer > snapshot_end
              then raise (Corrupt "segment out of range");
              (* DUCKDB6/7 chunk checksum table (phase
                 38; phase 39 sub-chunks on DUCKDB7) *)
              let seg_chunk_bytes = chunk_bytes_of_format format in
              let seg_chunks =
                if format >= 6 then begin
                  let count = get_u32 () in
                  let expected =
                    (seg_len + seg_chunk_bytes - 1)
                    / seg_chunk_bytes
                  in
                  if count <> 0 && count <> expected then
                    raise
                      (Corrupt "segment chunk count mismatch");
                  bytes_exact (count * 8)
                end
                else ""
              in
              { seg_offset; seg_len; seg_rows; seg_chunks;
                seg_chunk_bytes })
        in
        let seg_total =
          Array.fold_left (fun acc seg -> acc + seg.seg_rows) 0 segments
        in
        if seg_total <> row_count then
          raise (Corrupt "directory row count mismatch");
        make_table name columns [] row_count
          (Some
             { st_path = path; st_ino = stat_ino path;
               st_format = format;
               st_segments = segments;
               st_cache = Array.make n_segs None }))
  in
  let names = List.map (fun t -> t.name) tables in
  if List.length (List.sort_uniq String.compare names) <> List.length names
  then raise (Corrupt "duplicate table");
  db.tables <- tables;
  db.packed_segments <-
    Array.of_list
      (List.sort
         (fun a b -> compare a.seg_offset b.seg_offset)
         (List.concat_map
            (fun t ->
              match t.snap with
              | None -> []
              | Some st ->
                  Array.to_list st.st_segments
                  |> List.filter (fun seg ->
                         seg.seg_chunks <> ""))
            tables));
  let n_indexes = get_u32 () in
  if n_indexes > max_tables * max_columns then
    raise (Corrupt "too many indexes");
  db.indexes <-
    List.init n_indexes (fun _ ->
        let ki_table = get_str () in
        let ki_column = get_str () in
        let offset = get_u64 () in
        let len = get_u32 () in
        if
          offset < dir_end || len < 1 || len > max_record_bytes
          || offset + 4 + len + trailer > snapshot_end
        then raise (Corrupt "index segment out of range");
        (match find_table db ki_table with
         | Some t when column_index t.columns ki_column <> None -> ()
         | _ -> raise (Corrupt "index on unknown table/column"));
        { ki_table; ki_column; ki_snap = Some (offset, len);
          ki_cache = None; ki_sorted = None;
          ki_cache_streamed_bytes = 0 });
  if !cur <> payload_len then
    raise (Corrupt "trailing bytes in directory");
  db.load_directory_streamed_bytes <- payload_len;
  snapshot_end

(* Load a DUCKDB3/4 file lazily: header + directory +
   journal tail only.  Segment and index payloads are
   validated on first touch (see materialize_impl / index
   cache build). *)
let deserialize_v34 format fd path file_size =
  let trailer = frame_trailer_len format in
  let db = open_db () in
  db.schema_version <- 0;
  let read_frame_seq offset =
    if offset + 4 > file_size then raise (Corrupt "truncated");
    let len = u32_of_string (read_exact_at fd offset 4) 0 in
    if len < 1 || len > max_record_bytes then
      raise (Corrupt "log record length out of range");
    if offset + 4 + len + trailer > file_size then
      raise (Corrupt "truncated");
    (read_frame_at format fd offset len, offset + 4 + len + trailer)
  in
  let header, pos = read_frame_seq (String.length magic_v3) in
  if header = "" || header.[0] <> 'H' then
    raise (Corrupt "missing header record");
  let cur = { data = header; pos = 1 } in
  let version = get_u32 cur in
  if cur.pos <> String.length header then
    raise (Corrupt "trailing bytes in header");
  if version > current_schema_version then
    raise
      (Unsupported
         ("duck schema version " ^ string_of_int version
          ^ " is newer than this build supports (up to "
          ^ string_of_int current_schema_version
          ^ "); file left untouched"));
  db.schema_version <- version;
  let snapshot_end =
    if format >= 4 then
      parse_directory_streamed db format fd path file_size pos
    else begin
      let directory, dir_end = read_frame_seq pos in
      parse_directory_whole db format path file_size directory
        dir_end
    end
  in
  (* set before journal replay: phase-27 keyed replay builds
     index caches from the persisted index segments *)
  db.base_path <- Some path;
  db.base_format <- format;
  (* Journal tail (phase 42 conclusion): an *incomplete*
     frame at the tail -- short header, or a plausible
     length whose payload/trailer never landed -- is a
     torn append: it was never fsync-acknowledged, so it
     drops here and the next save truncates it.  A
     *complete* but invalid tail (length out of range,
     checksum mismatch, bad op) is not auto-dropped:
     bit rot in a committed frame looks exactly like
     appended garbage, and silently dropping it would
     lose committed rows without a trace.  It errors
     with the journal offset so an operator can truncate
     explicitly; the file is left untouched.  Bytes
     after [snapshot_end] are journal by definition;
     the directory frame checksum protects
     [snapshot_end] itself. *)
  let pos = ref snapshot_end in
  let torn = ref false in
  while (not !torn) && !pos < file_size do
    if file_size - !pos < 4 then torn := true
    else begin
      let len = u32_of_string (read_exact_at fd !pos 4) 0 in
      if len < 1 || len > max_record_bytes then
        raise
          (Corrupt
             (Printf.sprintf
                "log record length out of range at journal \
                 offset %d (file size %d); tail garbage is \
                 not auto-dropped, file left untouched"
                !pos file_size));
      if file_size - !pos < 4 + len + trailer then torn := true
      else begin
        let verify_error msg =
          Printf.sprintf
            "%s at journal offset %d (file size %d); \
             tail garbage is not auto-dropped, file \
             left untouched"
            msg !pos file_size
        in
        (* phase 152/156: a journal frame on a lane64
           format replays streamed -- batch ('A') frames
           since phase 152, bare single-op frames since
           phase 156; the leading byte only routes --
           the streamed checksum still proves the frame
           before any op applies, so a corrupt leading
           byte fails either way with the same message.
           A batch frame too short to hold its op count
           and the MD5-trailer format keep the
           whole-frame read *)
        let leading =
          if format >= 4 then (read_exact_at fd (!pos + 4) 1).[0]
          else '\000'
        in
        let applied =
          if format >= 4 && len >= 5 && leading = 'A' then
            replay_batch_frame_streamed db fd !pos len
              verify_error
          else if format >= 4 && leading <> 'A' then
            replay_single_frame_streamed db fd !pos len
              verify_error
          else begin
            let payload =
              try read_frame_at format fd !pos len
              with Corrupt msg ->
                raise (Corrupt (verify_error msg))
            in
            apply_op db payload
          end
        in
        db.journal_base_frames <-
          db.journal_base_frames + applied;
        db.journal_base_real_frames <-
          db.journal_base_real_frames + 1;
        pos := !pos + 4 + len + trailer
      end
    end
  done;
  db.base_path <- Some path;
  db.base_len <- !pos;
  db.base_ino <- stat_ino path;
  db.snapshot_len <- snapshot_end;
  db.base_torn <- !torn;
  db.base_torn_bytes <- (if !torn then file_size - !pos else 0);
  db.base_format <- format;
  db

(* ---- declared key indexes: create / lookup (phase 25) ---- *)

let create_index db table column =
  match find_table db table with
  | None -> Error ("no such table: " ^ table)
  | Some t ->
      if column_index t.columns column = None then
        Error ("no such column: " ^ table ^ "." ^ column)
      else if
        List.exists
          (fun ki -> ki.ki_table = table && ki.ki_column = column)
          db.indexes
      then Ok ()
      else begin
        db.indexes <-
          db.indexes
          @ [ { ki_table = table; ki_column = column;
                ki_snap = None; ki_cache = None; ki_sorted = None;
                 ki_cache_streamed_bytes = 0 } ];
        journal db (JCreateIndex (table, column)) 64;
        Ok ()
      end

let declared_indexes db =
  List.map (fun ki -> (ki.ki_table, ki.ki_column)) db.indexes

let find_index db table column =
  List.find_opt
    (fun ki -> ki.ki_table = table && ki.ki_column = column)
    db.indexes

(* Phase 42 domain indexes: the primary/foreign keys the
   typed getters and domain list-by-key call sites probe
   by.  Declared by [Duck_backend.init_tables] on every
   load (duplicate declaration is a no-op, nothing
   journaled); a file written before this phase gains the
   declarations in memory, journals them with its next
   write, and persists the segments at its next
   snapshot/compaction.  Covering metadata is lengths/ints
   only, so even the 37-column session_v2 index carries no
   text content.  Tables whose only reads are genuine
   full lists (machine, account_state, session_inbox
   list, stats/search corpora) get no index. *)
let domain_indexes =
  [ ("kv", "key"); ("permission", "project_id");
    ("event_sequence", "aggregate_id");
    ("session_message", "id"); ("session_message", "session_id");
    ("session_v2", "id"); ("session_v2", "project_id");
    ("session_v2", "parent_id"); ("project", "id");
    ("workspace", "id"); ("project_directory", "project_id");
    ("worktree", "project_id"); ("space", "space");
    ("space", "key"); ("instruction_entry", "session_id");
    ("instruction_state", "session_id"); ("session_inbox", "id");
    ("instruction_blob", "hash"); ("job", "notification_id");
    ("job", "session_id"); ("account", "id");
    ("control_account", "email"); ("event", "id");
    ("event", "aggregate_id"); ("session_asset", "id");
    ("session_asset", "session_id"); ("artifact", "id");
    ("automation", "id"); ("blob", "hash");
    ("blob_ref", "session_id"); ("blob_v2", "id");
    ("blob_v2", "hash"); ("blob_ref_v2", "session_id");
    ("blob_ref_v2", "blob_id"); ("codemode_repl_blob", "hash");
    ("codemode_repl_blob_ref", "session_id");
    ("codemode_repl_session", "session_id");
    ("session_part", "message_id"); ("session_part", "session_id");
    ("credential", "id"); ("credential", "integration_id");
    ("env_secret", "scope_key") ]

let init_domain_indexes db =
  List.fold_left
    (fun acc (table, column) ->
      Result.bind acc (fun () -> create_index db table column))
    (Ok ()) domain_indexes

(* Phase 83: drop the cached read fd, whoever opened it.
   The next lazy read reopens it.  In a fork child this
   closes only the child's copy of the inherited fd; the
   parent's fd and offset are unaffected. *)
let drop_snap_fd db =
  match db.snap_fd with
  | Some (_, _, fd) ->
      db.snap_fd <- None;
      (try Unix.close fd with Unix.Unix_error _ -> ())
  | None -> ()

(* Phase 83: call in a child right after [Unix.fork] to
   drop a snap fd inherited from the parent before it is
   ever used.  Optional: [base_fd] does the same check
   automatically on first use.  A no-op in the process
   that opened the fd, so calling it unconditionally
   after a fork (or not at all) is safe. *)
let after_fork db =
  match db.snap_fd with
  | Some (_, pid, _) when pid <> Unix.getpid () -> drop_snap_fd db
  | _ -> ()

let base_fd db path =
  match db.snap_fd with
  | Some (p, pid, fd) when p = path && pid = Unix.getpid () -> fd
  | _ ->
      (* Phase 83: an fd opened by another pid was inherited
         across fork and shares that process's file offset;
         never read through it.  Close our copy and open
         our own below. *)
      after_fork db;
      let fd = Unix.openfile path [ Unix.O_RDONLY ] 0 in
      (* Phase 82: a cached fd keeps reading the inode this
         db loaded even after a concurrent rename, which is
         correct; but a first open after such a rename would
         read the replacement file at this db's snapshot
         offsets and report phantom corruption (or worse,
         silently wrong rows).  Refuse explicitly instead. *)
      (match db.base_ino with
       | Some ino when db.base_path = Some path ->
           let found = (Unix.fstat fd).Unix.st_ino in
           if found <> ino then begin
             Unix.close fd;
             raise
               (Classified_error
                  (classified Other_error
                     (Printf.sprintf
                        "base file replaced under us (expected                          inode %d, found %d); reload and retry"
                        ino found)))
           end
       | _ -> ());
      db.snap_fd <- Some (path, Unix.getpid (), fd);
      fd

(* Phase 31 reused cold-read buffer.  [ensure_read_buf]
   grows geometrically up to the caller's need (callers cap
   reuse at [read_buf_max] and allocate fresh beyond it, so
   a pathological block/row cannot pin a huge buffer). *)
let read_buf_max = 8 * 1024 * 1024

let ensure_read_buf db n =
  if Bytes.length db.read_buf < n then
    db.read_buf <-
      Bytes.create
        (max n (min (2 * Bytes.length db.read_buf) read_buf_max));
  db.read_buf

(* Phase 32: [buf_off] lets a block read land directly in
   its arena slice; the common case is one [Unix.read]. *)
let read_exact_into_at_off fd offset buf buf_off len =
  ignore (Unix.lseek fd offset Unix.SEEK_SET);
  let n = Unix.read fd buf buf_off len in
  if n = len then ()
  else if n = 0 then raise (Corrupt "truncated")
  else begin
    let rec go got =
      if got < len then begin
        let n = Unix.read fd buf (buf_off + got) (len - got) in
        if n = 0 then raise (Corrupt "truncated");
        go (got + n)
      end
    in
    go n
  end

let read_exact_into_at fd offset buf len =
  read_exact_into_at_off fd offset buf 0 len

(* Phase 51: adaptive span gap for sparse scattered
   cold lists.  Span coalescing (phases 31/39/48)
   merges rows whose gap is <= 8 KiB into one span
   read (span <= 1 MiB); a list whose rows are
   scattered hundreds of KiB apart (one session's
   rows interleaved with 200 others) therefore stays
   one random read per row, which on a cold page
   cache measured 0.125s for 50 scattered 2 KiB rows
   over a 21 MiB file (0.879s for 200 rows over
   42 MiB) against 0.022s/0.046s for a cold
   sequential read of the whole file, while the same
   lists warm cost 0.3ms/1.1ms.  Widening the gap
   unconditionally would fix the cold case and
   regress the warm one (reading every gap byte from
   cache), which is why phases 48-50 left it.

   The discriminator is the span reads themselves:
   a cold random read of a small span is
   latency-dominated (measured median 1.7-2.3ms,
   p10 1.44ms, on the workspace disk), a warm one
   costs ~2us -- three orders of magnitude apart.
   Each span fetch starts narrow (today's bounds)
   and times its small-span (<= 256 KiB) reads; two
   reads at >= 1ms switch the rest of this fetch to
   wide bounds (gap <= 1 MiB, span <= [read_buf_max],
   so the reused buffer still caps allocation).
   Warm fetches never switch -- their span plan is
   byte-for-byte today's, at the cost of two
   [gettimeofday] calls per small span -- and a
   partly-resident file switches when the reads
   actually turn slow.  The 1 MiB wide gap bounds
   read amplification: merging a gap larger than
   that to save one random read is not assumed to
   pay on any disk, so ultra-sparse lists stay
   random.  Gap bytes are read but never verified,
   exactly as narrow-span gap bytes are today;
   every needed row/chunk still verifies in full
   before use.  State is per fetch call, never
   retained on the db.  No format change. *)
type span_adapt = {
  mutable sa_slow : int;
  mutable sa_wide : bool;
}

let span_adapt_create () = { sa_slow = 0; sa_wide = false }

let span_gap_bound a =
  if a.sa_wide then 1024 * 1024 else 8192

let span_len_bound a =
  if a.sa_wide then read_buf_max else 1024 * 1024

let span_adapt_observe a span_len elapsed =
  if
    (not a.sa_wide) && span_len <= 256 * 1024
    && elapsed >= 0.001
  then begin
    a.sa_slow <- a.sa_slow + 1;
    if a.sa_slow >= 2 then a.sa_wide <- true
  end

let read_span_adapt a fd offset buf span_len =
  if a.sa_wide || span_len > 256 * 1024 then
    read_exact_into_at fd offset buf span_len
  else begin
    let t0 = Unix.gettimeofday () in
    read_exact_into_at fd offset buf span_len;
    span_adapt_observe a span_len
      (Unix.gettimeofday () -. t0)
  end

(* ---- phase 28 sorted ('Y') index segment probe ----

   First probe reads only the header + block directory
   (MD5-verified) and caches the descriptor; each probe
   then binary-searches the directory for block(s) whose
   [first, last] key range can hold the key, fetches and
   MD5-verifies those blocks (cached), and binary-searches
   the block's entry offset table, decoding only matching
   entries.  Nothing is parsed for keys that are not
   asked about. *)

(* Phase 82: index checksum failures carry their location
   (table/column or block offset, expected vs actual) so a
   corrupt file report identifies which segment is bad
   instead of a bare "checksum mismatch". *)
let hex_of_string s =
  let buf = Buffer.create (2 * String.length s) in
  String.iter
    (fun c -> Buffer.add_string buf (Printf.sprintf "%02x" (Char.code c)))
    s;
  Buffer.contents buf

let hex_of_int64 v = Printf.sprintf "%016Lx" v

(* Parse header + block directory from [data] (either the
   whole payload or exactly its header+directory prefix);
   [total_len] is the full payload length for bounds. *)
let parse_sorted_header data ki total_len =
  if
    data = ""
    || (data.[0] <> 'Y' && data.[0] <> 'Z' && data.[0] <> 'W'
        && data.[0] <> 'V' && data.[0] <> 'U' && data.[0] <> 'P')
  then raise (Corrupt "bad index record type");
  let covering =
    data.[0] = 'Z' || data.[0] = 'W' || data.[0] = 'V'
    || data.[0] = 'U' || data.[0] = 'P'
  in
  let lane =
    data.[0] = 'W' || data.[0] = 'V' || data.[0] = 'U'
    || data.[0] = 'P'
  in
  let slim = data.[0] = 'V' || data.[0] = 'U' in
  let compact = data.[0] = 'U' || data.[0] = 'P' in
  let packed = data.[0] = 'P' in
  let cur = { data; pos = 1 } in
  if get_str cur <> ki.ki_table || get_str cur <> ki.ki_column then
    raise (Corrupt "index segment mismatch");
  let n = get_u32 cur in
  if n > max_rows then raise (Corrupt "index over row bound");
  let block_entries = get_u32 cur in
  if block_entries < 1 || block_entries > max_rows then
    raise (Corrupt "index block size out of range");
  let n_blocks = get_u32 cur in
  let expected_blocks =
    if n = 0 then 0 else (n + block_entries - 1) / block_entries
  in
  if n_blocks <> expected_blocks then
    raise (Corrupt "index block count mismatch");
  let dir_len = get_u32 cur in
  let meta_cols = if covering then get_u32 cur else 0 in
  if meta_cols > max_columns then
    raise (Corrupt "index meta column count out of range");
  let header_prefix_len = cur.pos in
  let blocks_start = header_prefix_len + 16 + dir_len in
  if blocks_start > total_len || blocks_start > String.length data
  then raise (Corrupt "index directory out of range");
  need cur (16 + dir_len);
  let dir_md5 = String.sub data header_prefix_len 16 in
  let dir_bytes =
    String.sub data (header_prefix_len + 16) dir_len
  in
  let dir_actual =
    Digest.string (String.sub data 0 header_prefix_len ^ dir_bytes)
  in
  if dir_actual <> dir_md5 then
    raise
      (Corrupt
         (Printf.sprintf
            "index directory checksum mismatch on %s.%s              (segment payload %d bytes, expected %s, actual %s)"
            ki.ki_table ki.ki_column total_len
            (hex_of_string dir_md5) (hex_of_string dir_actual)));
  cur.pos <- header_prefix_len + 16;
  let prev_last = ref None in
  let blocks =
    Array.init n_blocks (fun _ ->
        let blk_first =
          if compact then get_cell_compact cur else get_cell cur
        in
        let blk_last =
          if compact then get_cell_compact cur else get_cell cur
        in
        let blk_offset = get_u32 cur in
        let blk_len = get_u32 cur in
        let checksum_len = if covering then 8 else 16 in
        need cur checksum_len;
        let blk_checksum =
          String.sub data cur.pos checksum_len
        in
        cur.pos <- cur.pos + checksum_len;
        if compare_cell blk_first blk_last > 0 then
          raise (Corrupt "index block key range inverted");
        (match !prev_last with
         | Some prev when compare_cell prev blk_first > 0 ->
             raise (Corrupt "index blocks out of order")
         | _ -> ());
        prev_last := Some blk_last;
        if
          blk_offset < blocks_start || blk_len < 4
          || blk_offset + blk_len > total_len
        then raise (Corrupt "index block out of range");
        { blk_first; blk_last; blk_offset; blk_len; blk_checksum;
          blk_first_est = key_estimate_value blk_first;
          blk_last_est = key_estimate_value blk_last })
  in
  if cur.pos <> blocks_start then
    raise (Corrupt "index directory length mismatch");
  ( { si_n = n; si_blocks = blocks;
      si_block_cache = Hashtbl.create 64;
      si_chunks = []; si_chunk_used = 0; si_arena_bytes = 0;
      si_total_block_bytes =
        Array.fold_left (fun acc blk -> acc + blk.blk_len) 0 blocks;
      si_covering = covering; si_meta_cols = meta_cols;
      si_lane = lane; si_slim = slim; si_compact = compact;
      si_packed = packed; si_bulk_done = false },
    blocks_start )

(* Descriptor for the persisted segment, or [None] when it
   is a phase-25 'X' segment (full-parse path) or unknown
   (the full-parse path raises the honest error). *)
let sorted_descriptor db ki path offset len =
  match ki.ki_sorted with
  | Some si -> Some si
  | None ->
      let fd = base_fd db path in
      let chunk_len = min len 8192 in
      let chunk = read_exact_at fd (offset + 4) chunk_len in
      if
        chunk = ""
        || (chunk.[0] <> 'Y' && chunk.[0] <> 'Z'
            && chunk.[0] <> 'W' && chunk.[0] <> 'V'
            && chunk.[0] <> 'U' && chunk.[0] <> 'P')
      then None
      else begin
        (* measure header+directory, then read exactly that *)
        let cur = { data = chunk; pos = 1 } in
        ignore (get_str cur);
        ignore (get_str cur);
        ignore (get_u32 cur);
        ignore (get_u32 cur);
        ignore (get_u32 cur);
        let dir_len = get_u32 cur in
        if
          chunk.[0] = 'Z' || chunk.[0] = 'W' || chunk.[0] = 'V'
          || chunk.[0] = 'U' || chunk.[0] = 'P'
        then
          ignore (get_u32 cur);
        let needed = cur.pos + 16 + dir_len in
        if needed > len then
          raise (Corrupt "index directory out of range");
        let data =
          if needed <= chunk_len then String.sub chunk 0 needed
          else read_exact_at fd (offset + 4) needed
        in
        let si, _ = parse_sorted_header data ki len in
        ki.ki_sorted <- Some si;
        Some si
      end

(* Verify a block view in full before it is searched
   (phase 28/29 rule; phase-31 prefetched views verify on
   first touch, exactly like a block read on demand). *)
let verify_block_view si blk view =
  if not view.bv_verified then begin
    let actual_hex, checksum_ok =
      if si.si_lane then
        let actual =
          lane64_sub view.bv_data view.bv_start view.bv_len
        in
        ( hex_of_int64 actual,
          actual = String.get_int64_be blk.blk_checksum 0 )
      else if si.si_covering then
        let actual =
          fnv1a64_sub view.bv_data view.bv_start view.bv_len
        in
        ( hex_of_int64 actual,
          actual = String.get_int64_be blk.blk_checksum 0 )
      else
        let actual =
          Digest.substring view.bv_data view.bv_start view.bv_len
        in
        (hex_of_string actual, actual = blk.blk_checksum)
    in
    if not checksum_ok then
      raise
        (Corrupt
           (Printf.sprintf
              "index block checksum mismatch at block offset                %d (block %d bytes, expected %s, actual %s)"
              blk.blk_offset blk.blk_len
              (hex_of_string blk.blk_checksum) actual_hex));
    view.bv_verified <- true
  end

(* Phase 32 block arena: cached blocks live in bump-
   allocated chunks owned by the index descriptor, so a
   first touch reads the block straight into its cached
   home -- no transient buffer, no second-touch re-read /
   re-verify / copy (phase 31), and no per-block string
   allocation (the allocation page faults phase 31
   measured).  Retained chunk bytes are capped per index;
   past the cap (or the block-count cap) the cache and
   chunks reset wholesale together.  A view is only used
   by the probe that fetched it, before any later
   [block_view_for_probe] call can reset the arena, and
   bump writes never touch an earlier slice, so a cached
   view's bytes are stable while it is cached.  A corrupt
   block is verified before caching and never enters the
   cache; its arena slice is simply wasted until reset. *)
let block_arena_cap = 16 * 1024 * 1024
let block_cache_cap = 256

let arena_reset si =
  Hashtbl.clear si.si_block_cache;
  si.si_chunks <- [];
  si.si_chunk_used <- 0;
  si.si_arena_bytes <- 0

(* Bump-allocate [len] bytes; [None] when [len] alone
   exceeds the cap (caller allocates fresh). *)
let arena_alloc si len =
  if len > block_arena_cap then None
  else begin
    if Hashtbl.length si.si_block_cache >= block_cache_cap then
      arena_reset si;
    match si.si_chunks with
    | chunk :: _
      when si.si_chunk_used + len <= Bytes.length chunk ->
        let off = si.si_chunk_used in
        si.si_chunk_used <- off + len;
        Some (chunk, off)
    | _ ->
        if si.si_arena_bytes + len > block_arena_cap then
          arena_reset si;
        let wanted =
          min (4 * 1024 * 1024)
            (max (64 * 1024) si.si_total_block_bytes)
        in
        let chunk_len =
          max len
            (min wanted (block_arena_cap - si.si_arena_bytes))
        in
        let chunk = Bytes.create chunk_len in
        si.si_chunks <- chunk :: si.si_chunks;
        si.si_chunk_used <- len;
        si.si_arena_bytes <- si.si_arena_bytes + chunk_len;
        Some (chunk, 0)
  end

(* Phase 33 adaptive bulk arena fill.  Once probes have
   touched [bulk_trigger_blocks] distinct blocks of an
   index that still has at least as many untouched blocks
   (a scattered-scan workload, not a few lookups), read
   Phase 37: the touched blocks must also be at least a
   quarter of the index.  A hundred-node reverse closure
   touches ~15 blocks of a 124-block adjacency index;
   bulk-reading the remaining 109 blocks cost more than
   the closure itself (cold closure 2.2ms with the fill,
   0.8ms without, warm unchanged).  Scattered key lookup
   still crosses the quarter quickly (16 of 63 blocks on
   defgraph large) and keeps the sequential fill;
   [prefetch_index] is the explicit form for a walk the
   caller knows is coming.
   every block in one sequential read into a single arena
   chunk and cache the views unverified: verification
   still happens in full on first touch of each block, so
   a corrupt untouched block neither errors nor is
   searched, exactly as with per-block reads; the win is
   kernel readahead and one syscall instead of scattered
   random reads when the file pages were evicted (the
   slow-round shape phase 33 localized).  Only when the
   whole index fits the arena cap; attempted once per
   descriptor.  A failed bulk read (truncated or unreadable
   untouched tail) returns [false] and the caller takes
   the per-block path, so only the touched block's own
   error surfaces. *)
let bulk_trigger_blocks = 12

let bulk_fill_arena db path frame_offset si =
  si.si_bulk_done <- true;
  let blocks = si.si_blocks in
  let n_blocks = Array.length blocks in
  let contiguous = ref true in
  for i = 1 to n_blocks - 1 do
    if
      blocks.(i).blk_offset
      <> blocks.(i - 1).blk_offset + blocks.(i - 1).blk_len
    then contiguous := false
  done;
  if not !contiguous then false
  else
    try
      let fd = base_fd db path in
      let total = si.si_total_block_bytes in
      (* reuse the head arena chunk when it already holds
         the whole index (the common case: the first chunk
         is sized to the index total): its pages are partly
         faulted in and no second multi-MB allocation feeds
         the major GC.  Cached views into it are dropped
         with the reset below; no caller holds a view
         across a [block_view_for_probe] call. *)
      let chunk =
        match si.si_chunks with
        | chunk :: _ when Bytes.length chunk >= total -> chunk
        | _ -> Bytes.create total
      in
      (* phase 39: packed entry-offset prefix sums, decoded
         keys and probe counts are functions of the block
         bytes alone, so they survive the fill instead of
         being rebuilt on the next probe of an
         already-probed block *)
      let saved =
        Array.init n_blocks (fun bi ->
            match Hashtbl.find_opt si.si_block_cache bi with
            | Some view ->
                (view.bv_offsets, view.bv_keys, view.bv_probes)
            | None -> (None, None, 0))
      in
      (* drop the old arena before the read so retained
         bytes never exceed the cap; on failure the cache
         is simply cold again and [si_bulk_done] prevents
         a retry *)
      arena_reset si;
      read_exact_into_at_off fd
        (frame_offset + 4 + blocks.(0).blk_offset)
        chunk 0 total;
      si.si_chunks <- [ chunk ];
      si.si_chunk_used <- total;
      si.si_arena_bytes <- Bytes.length chunk;
      let first_offset = blocks.(0).blk_offset in
      Array.iteri
        (fun bi blk ->
          let bv_offsets, bv_keys, bv_probes = saved.(bi) in
          Hashtbl.replace si.si_block_cache bi
            { bv_data = Bytes.unsafe_to_string chunk;
              bv_start = blk.blk_offset - first_offset;
              bv_len = blk.blk_len; bv_verified = false;
              bv_offsets; bv_keys; bv_probes;
              bv_memo_i = -1; bv_memo_offset = 0 })
        blocks;
      true
    with Corrupt _ | Unix.Unix_error _ -> false

(* Block view for one probe, checksum-verified in full
   before it is searched.  Phase 32: a cache miss reads
   the block once into the index arena (single and batch
   probes alike) and caches the verified view, so repeat
   probes -- the next single lookup, the next batch --
   search memory instead of re-reading the block.
   Oversized blocks allocate fresh and cache directly,
   as before.  Phase 33: a miss past the bulk trigger
   first tries the one-read bulk fill above. *)
let block_view_for_probe db path frame_offset si bi =
  let blk = si.si_blocks.(bi) in
  match Hashtbl.find_opt si.si_block_cache bi with
  | Some view ->
      verify_block_view si blk view;
      view
  | None
    when (not si.si_bulk_done)
         && Hashtbl.length si.si_block_cache
            >= bulk_trigger_blocks
         && 4 * Hashtbl.length si.si_block_cache
            >= Array.length si.si_blocks
         && 2 * Hashtbl.length si.si_block_cache
            <= Array.length si.si_blocks
         && si.si_total_block_bytes <= block_arena_cap
         && Array.length si.si_blocks <= block_cache_cap
         && bulk_fill_arena db path frame_offset si ->
      let view = Hashtbl.find si.si_block_cache bi in
      verify_block_view si blk view;
      view
  | None ->
      let fd = base_fd db path in
      let view =
        match arena_alloc si blk.blk_len with
        | Some (chunk, off) ->
            read_exact_into_at_off fd
              (frame_offset + 4 + blk.blk_offset)
              chunk off blk.blk_len;
            { bv_data = Bytes.unsafe_to_string chunk;
              bv_start = off; bv_len = blk.blk_len;
              bv_verified = false; bv_offsets = None;
              bv_keys = None; bv_probes = 0;
              bv_memo_i = -1; bv_memo_offset = 0 }
        | None ->
            { bv_data =
                read_exact_at fd
                  (frame_offset + 4 + blk.blk_offset) blk.blk_len;
              bv_start = 0; bv_len = blk.blk_len;
              bv_verified = false; bv_offsets = None;
              bv_keys = None; bv_probes = 0;
              bv_memo_i = -1; bv_memo_offset = 0 }
      in
      verify_block_view si blk view;
      Hashtbl.replace si.si_block_cache bi view;
      view

(* Compare the key cell encoded at [pos] in [data] (the
   entry must end by [limit], the block end) with [key]
   without allocating its text or a result tuple (phase
   32); same bounds and cell-size checks the cursor
   decoder made.  [key_cell_end] gives the position just
   past the cell for a match, re-checking the same
   bounds. *)
(* Phase 40: lexicographic compare of the [n] bytes at
   [data.[start ..]] with [wanted], no ref cells (the
   probe binary search calls this per step for Text
   keys). *)
let rec compare_text_go data start n wanted m i =
  if i >= n || i >= m then compare n m
  else
    let x = Char.code data.[start + i] in
    let y = Char.code wanted.[i] in
    if x < y then -1
    else if x > y then 1
    else compare_text_go data start n wanted m (i + 1)

let compare_text_at data start n wanted =
  compare_text_go data start n wanted (String.length wanted) 0

let compare_key_at data pos limit key =
  if pos < 0 || pos >= limit then
    raise (Corrupt "index entry out of range");
  let tag = data.[pos] in
  let entry_rank =
    match tag with
    | '\000' -> 0
    | '\001' ->
        if pos + 9 > limit then raise (Corrupt "truncated");
        1
    | '\002' ->
        if pos + 5 > limit then raise (Corrupt "truncated");
        let n = u32_of_string data (pos + 1) in
        if n > max_cell_bytes then
          raise (Corrupt "cell over bound");
        if pos + 5 + n > limit then raise (Corrupt "truncated");
        2
    | _ -> raise (Corrupt "bad cell tag")
  in
  let key_rank = match key with Null -> 0 | Int _ -> 1 | Text _ -> 2 in
  if entry_rank <> key_rank then compare entry_rank key_rank
  else
    match key with
    | Null -> 0
    | Int wanted ->
        Int64.compare (String.get_int64_be data (pos + 1)) wanted
    | Text wanted ->
        let n = u32_of_string data (pos + 1) in
        compare_text_at data (pos + 5) n wanted

let key_cell_end data pos limit =
  match data.[pos] with
  | '\000' -> pos + 1
  | '\001' ->
      if pos + 9 > limit then raise (Corrupt "truncated");
      pos + 9
  | '\002' ->
      if pos + 5 > limit then raise (Corrupt "truncated");
      let n = u32_of_string data (pos + 1) in
      if n > max_cell_bytes then raise (Corrupt "cell over bound");
      if pos + 5 + n > limit then raise (Corrupt "truncated");
      pos + 5 + n
  | _ -> raise (Corrupt "bad cell tag")

(* Phase 37 compact-key twins of [compare_key_at] /
   [key_cell_end] for 'U' entries; same bounds and
   cell-size checks. *)
(* Phase 40: rank and end packed in one int
   ([end lsl 2 lor rank]) so the probe compare allocates
   no tuple per binary-search step; bounds and cell-size
   checks unchanged. *)
let compact_key_shape data pos limit =
  if pos < 0 || pos >= limit then
    raise (Corrupt "index entry out of range");
  let tag = Char.code data.[pos] in
  if tag = 0 then ((pos + 1) lsl 2) lor 0
  else if tag >= 1 && tag <= 8 then begin
    if pos + 1 + tag > limit then raise (Corrupt "truncated");
    ((pos + 1 + tag) lsl 2) lor 1
  end
  else if tag = 9 then begin
    (* uvarint length, then bytes *)
    let rec varint p shift acc =
      if p >= limit then raise (Corrupt "truncated");
      if shift > 28 then raise (Corrupt "varint overflow");
      let b = Char.code data.[p] in
      let acc = acc lor ((b land 0x7f) lsl shift) in
      if b land 0x80 = 0 then (acc, p + 1)
      else varint (p + 1) (shift + 7) acc
    in
    let n, start = varint (pos + 1) 0 0 in
    if n > max_cell_bytes then raise (Corrupt "cell over bound");
    if start + n > limit then raise (Corrupt "truncated");
    ((start + n) lsl 2) lor 2
  end
  else if tag >= 16 then begin
    let n = tag - 16 in
    if pos + 1 + n > limit then raise (Corrupt "truncated");
    ((pos + 1 + n) lsl 2) lor 2
  end
  else raise (Corrupt "bad compact cell tag")

let compare_key_at_compact data pos limit key =
  let shape = compact_key_shape data pos limit in
  let entry_rank = shape land 3 in
  let entry_end = shape lsr 2 in
  let key_rank = match key with Null -> 0 | Int _ -> 1 | Text _ -> 2 in
  if entry_rank <> key_rank then compare entry_rank key_rank
  else
    match key with
    | Null -> 0
    | Int wanted ->
        let tag = Char.code data.[pos] in
        compact_int_compare data (pos + 1) tag wanted
    | Text wanted ->
        let tag = Char.code data.[pos] in
        let n = entry_end - pos - 1 in
        let start, n =
          if tag = 9 then
            (* length prefix width is whatever remains *)
            let rec varint p shift acc =
              let b = Char.code data.[p] in
              let acc = acc lor ((b land 0x7f) lsl shift) in
              if b land 0x80 = 0 then (acc, p + 1)
              else varint (p + 1) (shift + 7) acc
            in
            let len, start = varint (pos + 1) 0 0 in
            (start, len)
          else (pos + 1, n)
        in
        compare_text_at data start n wanted

let key_cell_end_compact data pos limit =
  compact_key_shape data pos limit lsr 2

(* First block whose last key >= [key] (candidate start),
   by directory binary search. *)
let rec candidate_first_go blocks key lo hi =
  if lo >= hi then lo
  else
    let mid = (lo + hi) / 2 in
    if compare_cell blocks.(mid).blk_last key < 0 then
      candidate_first_go blocks key (mid + 1) hi
    else candidate_first_go blocks key lo mid

let candidate_first si key =
  candidate_first_go si.si_blocks key 0
    (Array.length si.si_blocks)

(* Candidate block range [first, past): blocks whose
   [first, last] range can hold [key].  Phase 32: one
   binary search, then walk forward while the next
   block's first key is still <= [key] -- that walk only
   crosses blocks a duplicate span actually reaches,
   which the caller probes anyway. *)
let rec candidate_range_go blocks n_blocks key past =
  if
    past < n_blocks
    && compare_cell blocks.(past).blk_first key <= 0
  then candidate_range_go blocks n_blocks key (past + 1)
  else past

let candidate_range si key =
  let blocks = si.si_blocks in
  let first = candidate_first si key in
  (first,
   candidate_range_go blocks (Array.length blocks) key first)

(* Skip [n] covering-metadata cells at [pos] without
   decoding values (full-row probes); shape and bounds
   checked exactly as [skip_cell_meta] did.  Returns the
   position just past them. *)
let skip_meta_cells data pos limit n =
  let rec cells pos k =
    if k = 0 then pos
    else begin
      if pos >= limit then raise (Corrupt "truncated");
      match data.[pos] with
      | '\000' -> cells (pos + 1) (k - 1)
      | '\001' | '\002' ->
          let rec varint p count =
            if count > 16 then raise (Corrupt "varint overflow");
            if p >= limit then raise (Corrupt "truncated");
            let b = Char.code data.[p] in
            if b land 0x80 <> 0 then varint (p + 1) (count + 1)
            else p + 1
          in
          cells (varint (pos + 1) 0) (k - 1)
      | _ -> raise (Corrupt "bad meta tag")
    end
  in
  cells pos n

(* Phase 37 compact-metadata twin of [skip_meta_cells]. *)
let skip_meta_cells_compact data pos limit n =
  let rec cells pos k =
    if k = 0 then pos
    else begin
      if pos >= limit then raise (Corrupt "truncated");
      let tag = Char.code data.[pos] in
      if tag = 0 || tag >= 16 then cells (pos + 1) (k - 1)
      else if tag >= 1 && tag <= 8 then begin
        if pos + 1 + tag > limit then
          raise (Corrupt "truncated");
        cells (pos + 1 + tag) (k - 1)
      end
      else if tag = 9 then begin
        let rec varint p count =
          if count > 16 then raise (Corrupt "varint overflow");
          if p >= limit then raise (Corrupt "truncated");
          let b = Char.code data.[p] in
          if b land 0x80 <> 0 then varint (p + 1) (count + 1)
          else p + 1
        in
        cells (varint (pos + 1) 0) (k - 1)
      end
      else raise (Corrupt "bad compact meta tag")
    end
  in
  cells pos n

(* Phase 33 bounded uvarint at [pos] (the 'V' row length):
   value and next position, every byte checked against
   [limit]; a value needing more than 35 bits is over any
   row bound and reported as overflow. *)
let uvarint_at data pos limit =
  let rec go p shift acc =
    if p >= limit then raise (Corrupt "truncated");
    if shift > 28 then raise (Corrupt "varint overflow");
    let b = Char.code data.[p] in
    let acc = acc lor ((b land 0x7f) lsl shift) in
    if b land 0x80 = 0 then (acc, p + 1)
    else go (p + 1) (shift + 7) acc
  in
  go pos 0 0

(* Phase 37 bounded zigzag varint at [pos] (the 'U' row
   offset delta): value and next position.  Deltas are
   bounded by the file size, so the [uvarint_at] 35-bit
   bound applies to the encoded value. *)
let zigzag_at data pos limit =
  let v, p = uvarint_at data pos limit in
  ((v lsr 1) lxor (-(v land 1)), p)

(* Phase 40: tuple- and ref-free varint values for probe
   hot paths; same bounds as [uvarint_at] / [zigzag_at].
   The restart-chain offset walk and the delta-key
   compare call these per entry step, where the tuple
   (and the old ref cells) were pure allocation. *)
let rec uvarint_value_go data limit p shift acc =
  if p >= limit then raise (Corrupt "truncated");
  if shift > 28 then raise (Corrupt "varint overflow");
  let b = Char.code data.[p] in
  let acc = acc lor ((b land 0x7f) lsl shift) in
  if b land 0x80 = 0 then acc
  else uvarint_value_go data limit (p + 1) (shift + 7) acc

let uvarint_value_at data pos limit =
  uvarint_value_go data limit pos 0 0

let zigzag_value_at data pos limit =
  let v = uvarint_value_at data pos limit in
  (v lsr 1) lxor (-(v land 1))

(* End position of the varint at [pos], same bounds and
   overflow checks as [uvarint_at]; for fields the probe
   only skips, where the (value, end) tuple was pure
   allocation. *)
let rec uvarint_end_go data limit p shift =
  if p >= limit then raise (Corrupt "truncated");
  if shift > 28 then raise (Corrupt "varint overflow");
  if Char.code data.[p] land 0x80 = 0 then p + 1
  else uvarint_end_go data limit (p + 1) (shift + 7)

let uvarint_end_at data pos limit =
  uvarint_end_go data limit pos 0

(* Phase 41: full-width (64-bit) zigzag decode for packed
   Int key/metadata deltas.  The writer delta-codes
   against the block base in int64, so a block spanning
   more than 2^34 of key range writes a delta the
   35-bit [zigzag_value_at] rejected as overflow -- such
   rows were unreadable through the probe (the full-parse
   path, [get_zigzag], always accepted them).  Bounds
   match [get_uvarint]: at most 10 bytes, the 10th
   carrying only bit 63. *)
let rec uvarint_end64_go data limit p shift =
  if p >= limit then raise (Corrupt "truncated");
  let b = Char.code data.[p] in
  if shift > 63 || (shift = 63 && b > 1) then
    raise (Corrupt "varint overflow");
  if b land 0x80 = 0 then p + 1
  else uvarint_end64_go data limit (p + 1) (shift + 7)

let uvarint_end64_at data pos limit =
  uvarint_end64_go data limit pos 0

let zigzag_int64_at data pos limit =
  let rec go p shift acc =
    if p >= limit then raise (Corrupt "truncated");
    let b = Char.code data.[p] in
    if shift > 63 || (shift = 63 && b > 1) then
      raise (Corrupt "varint overflow");
    let acc =
      Int64.logor acc
        (Int64.shift_left (Int64.of_int (b land 0x7f)) shift)
    in
    if b land 0x80 = 0 then acc else go (p + 1) (shift + 7) acc
  in
  let v = go pos 0 0L in
  Int64.logxor (Int64.shift_right_logical v 1)
    (Int64.neg (Int64.logand v 1L))

(* Phase 38 'P' packed-entry field helpers.  Tag 10 is
   the delta marker in both key and metadata position
   (reserved in the compact cell encoding): key delta
   is relative to the previous entry's Int key, metadata
   delta to the previous entry's same-column Int
   metadata; both chains restart every 16 entries with
   an absolute compact cell, so any entry decodes by
   walking at most 15 predecessors in its block. *)
let packed_key_end data pos limit =
  if pos < 0 || pos >= limit then
    raise (Corrupt "index entry out of range");
  if Char.code data.[pos] = 10 then
    uvarint_end64_at data (pos + 1) limit
  else key_cell_end_compact data pos limit

(* Key cell of packed entry [i]: a tag-10 Int key is
   delta-coded against the block's first key [base]
   (carried in the block directory), anything else is a
   full compact cell. *)
let packed_key_at data limit entry_pos base i =
  let pos = entry_pos i in
  if pos < 0 || pos >= limit then
    raise (Corrupt "index entry out of range");
  if Char.code data.[pos] = 10 then
    match base with
    | Int base ->
        Int
          (Int64.add base
             (zigzag_int64_at data (pos + 1) limit))
    | _ -> raise (Corrupt "packed key delta without base")
  else begin
    let cur = { data; pos } in
    let k = get_cell_compact cur in
    if cur.pos > limit then
      raise (Corrupt "index entry out of range");
    k
  end

(* Skip [n] packed metadata cells at [pos]. *)
let rec skip_meta_cells_packed data pos limit n =
  if n = 0 then pos
  else begin
    if pos >= limit then raise (Corrupt "truncated");
    if Char.code data.[pos] = 10 then
      skip_meta_cells_packed data
        (uvarint_end64_at data (pos + 1) limit) limit (n - 1)
    else
      skip_meta_cells_packed data
        (skip_meta_cells_compact data pos limit 1) limit
        (n - 1)
  end

(* Decode [n] packed metadata cells at [pos], updating
   [prev] (per-column previous Int metadata, [None] when
   the previous entry's column was not Int).  Returns
   the metadata list and the position just past it. *)
let packed_meta_at data pos limit n prev =
  let cur = { data; pos } in
  let meta =
    List.init n (fun m ->
        if cur.pos >= limit then raise (Corrupt "truncated");
        if Char.code data.[cur.pos] = 10 then begin
          let d = zigzag_int64_at data (cur.pos + 1) limit in
          cur.pos <-
            uvarint_end64_at data (cur.pos + 1) limit;
          match prev.(m) with
          | Some base ->
              let v = Int64.add base d in
              prev.(m) <- Some v;
              Meta_int v
          | None ->
              raise (Corrupt "packed meta delta without base")
        end
        else begin
          let cell = get_cell_meta_compact cur in
          prev.(m) <-
            (match cell with
             | Meta_int v -> Some v
             | _ -> None);
          cell
        end)
  in
  if cur.pos > limit then
    raise (Corrupt "index entry out of range");
  (meta, cur.pos)

(* Phase 32 interpolation estimate for [key]'s position
   in a block of [count] entries, from the directory's
   first/last keys: exact for uniformly spread Int keys,
   close for uniform Text keys (first six bytes as a
   big-endian fraction).  [None] when the key shape or
   range gives no estimate; the caller then binary
   searches, and after one estimated probe it binary
   searches the narrowed range, so the worst case stays
   logarithmic and the result is identical either way. *)
(* Phase 40: -1 for no estimate, instead of an option
   allocation per probe. *)
let probe_estimate blk key count =
  let fa = blk.blk_first_est and fb = blk.blk_last_est in
  if fb <= fa then -1
  else
    match blk.blk_first with
    | Int _ -> (
        match key with
        | Int _ ->
            let r =
              (key_estimate_value key -. fa) /. (fb -. fa)
            in
            if r <= 0.0 then 0
            else if r >= 1.0 then count - 1
            else int_of_float (r *. float_of_int count)
        | _ -> -1)
    | Text _ -> (
        match key with
        | Text _ ->
            let r =
              (key_estimate_value key -. fa) /. (fb -. fa)
            in
            if r <= 0.0 then 0
            else if r >= 1.0 then count - 1
            else int_of_float (r *. float_of_int count)
        | _ -> -1)
    | Null -> -1

(* Phase 40: probe helpers at top level.  As closures
   inside [probe_block] they allocated an environment
   block per probed key (entry position, key compare,
   compact row offset, plus their ref cells); the batch
   and single chains both probe once per key, so the
   allocation sat on every lookup.  Semantics identical
   to the closure forms. *)
let probe_entry_pos si packed_offsets bytes base i =
  base
  + (if si.si_packed then packed_offsets.(i)
     else if si.si_slim then
       (Char.code bytes.[base + 4 + (2 * i)] lsl 8)
       lor Char.code bytes.[base + 5 + (2 * i)]
     else u32_of_string bytes (base + 4 + (4 * i)))

let probe_compare_at si bytes limit key pos =
  if si.si_compact then
    compare_key_at_compact bytes pos limit key
  else compare_key_at bytes pos limit key

(* Packed keys may be delta-coded (Int keys only, tag
   10); a full compact key compares in place exactly as
   'U', a delta key reconstructs from the block base,
   and a view probed repeatedly caches every decoded key
   for O(1) warm compares (see [probe_block]). *)
let probe_compare_i si blk key view packed_offsets bytes
    base limit i =
  if si.si_packed then
    match view.bv_keys with
    | Some keys -> compare_cell keys.(i) key
    | None ->
        let pos =
          probe_entry_pos si packed_offsets bytes base i
        in
        if Char.code bytes.[pos] <> 10 then
          probe_compare_at si bytes limit key pos
        else
          (match key with
           | Int wanted -> (
               match blk.blk_first with
               | Int first ->
                   (* phase 41: native-int compare when the
                      encoded delta is short and the base
                      and wanted fit with headroom (no int64
                      boxing per step); a longer delta (a
                      block spanning > 2^34 of key range)
                      decodes full-width *)
                   (match
                      (try
                         Some
                           (zigzag_value_at bytes (pos + 1)
                              limit)
                       with Corrupt _ -> None)
                    with
                   | Some d -> begin
                     if
                       first >= -2305843009213693952L
                       && first < 2305843009213693952L
                       && wanted >= -4611686018427387904L
                       && wanted < 4611686018427387904L
                     then
                       compare
                         (Int64.to_int first + d)
                         (Int64.to_int wanted)
                     else
                       Int64.compare
                         (Int64.add first (Int64.of_int d))
                         wanted
                   end
                    | None ->
                        Int64.compare
                          (Int64.add first
                             (zigzag_int64_at bytes (pos + 1)
                                limit))
                          wanted)
               | _ ->
                   raise
                     (Corrupt
                        "packed key delta without base"))
           | Text _ -> -1 (* Int delta key < Text *)
           | Null -> 1 (* Int delta key > Null *))
  else
    probe_compare_at si bytes limit key
      (probe_entry_pos si packed_offsets bytes base i)

(* Phase 37 'U'/'P' row offset for entry [i]: absolute
   uvarint at the restart entry [i - i mod 16], zigzag
   deltas after it; at most 15 key skips + varint reads,
   resuming from the view memo when it lies inside the
   same restart group (phase 40). *)
let probe_compact_row_offset si view packed_offsets bytes
    base limit i =
  if view.bv_memo_i = i then view.bv_memo_offset
  else begin
    let restart = i - (i mod 16) in
    let offset = ref 0 in
    let from =
      if view.bv_memo_i >= restart && view.bv_memo_i < i
      then begin
        offset := view.bv_memo_offset;
        view.bv_memo_i + 1
      end
      else restart
    in
    for j = from to i do
      let pos =
        probe_entry_pos si packed_offsets bytes base j
      in
      let p =
        if si.si_packed then packed_key_end bytes pos limit
        else key_cell_end_compact bytes pos limit
      in
      if j = restart then
        offset := uvarint_value_at bytes p limit
      else
        offset := !offset + zigzag_value_at bytes p limit
    done;
    if !offset < 0 then
      raise (Corrupt "index row offset out of range");
    view.bv_memo_i <- i;
    view.bv_memo_offset <- !offset;
    !offset
  end

(* Leftmost entry with key >= [key] in [lo, hi). *)
let rec probe_search si blk key view packed_offsets bytes
    base limit lo hi =
  if lo >= hi then lo
  else
    let mid = (lo + hi) / 2 in
    if
      probe_compare_i si blk key view packed_offsets bytes
        base limit mid
      < 0
    then
      probe_search si blk key view packed_offsets bytes
        base limit (mid + 1) hi
    else
      probe_search si blk key view packed_offsets bytes
        base limit lo mid

(* Phase 41: where matched probe entries go.  [List_sink]
   is the original entry-list form (single lookup,
   metadata batch); [Emit_sink (emit, ki)] is the fused
   batch form -- each matched entry is handed straight
   to the batch fetch arrays as (ki, offset, len,
   checksum), so no entry tuple, cons cell, per-key list
   or [List.rev] is allocated per key.  The decode body
   is shared, so both forms validate identically. *)
type probe_sink =
  | List_sink of (index_entry * cell_meta list option) list ref
  | Emit_sink of (int -> int -> int -> row_checksum -> unit) * int

(* Phase 41: the matched-entry collect loop at top level
   (as a closure inside [probe_block] its environment
   block cost more than the ref cells it replaced). *)
let rec probe_collect ~want_meta si blk key view packed_offsets
    bytes base limit count i sink =
  if i >= count then ()
  else begin
    let pos = probe_entry_pos si packed_offsets bytes base i in
    if
      probe_compare_i si blk key view packed_offsets bytes
        base limit i
      <> 0
    then ()
    else begin
    let p =
      if si.si_packed then packed_key_end bytes pos limit
      else if si.si_compact then
        key_cell_end_compact bytes pos limit
      else key_cell_end bytes pos limit
    in
    (* 'U': row offset restart/delta (see
       [compact_row_offset]), row len uvarint, lane
       checksum, compact metadata.  'V': row offset
       u32be, row len uvarint, lane checksum; older: row
       offset u64be, row len u32be, checksum, seq u32be.
       Phase 33: the 8-byte checksum is read as an
       [int64] value, no substring copy. *)
    let row_offset, row_len, checksum, seq, p =
      if si.si_packed then begin
        (* phase 38: as 'U' but no per-entry checksum;
           segment chunk checksums verify the row *)
        let row_offset =
          probe_compact_row_offset si view packed_offsets
            bytes base limit i
        in
        let p = uvarint_end_at bytes p limit in
        let row_len = uvarint_value_at bytes p limit in
        let p = uvarint_end_at bytes p limit in
        (row_offset, row_len, Chunk64, 0, p)
      end
      else if si.si_compact then begin
        let row_offset =
          probe_compact_row_offset si view packed_offsets
            bytes base limit i
        in
        let p = uvarint_end_at bytes p limit in
        let row_len = uvarint_value_at bytes p limit in
        let p = uvarint_end_at bytes p limit in
        if p + 8 > limit then raise (Corrupt "truncated");
        let checksum = Lane64 (String.get_int64_be bytes p) in
        (row_offset, row_len, checksum, 0, p + 8)
      end
      else if si.si_slim then begin
        if p + 4 > limit then raise (Corrupt "truncated");
        let row_offset = u32_of_string bytes p in
        let row_len, p = uvarint_at bytes (p + 4) limit in
        if p + 8 > limit then raise (Corrupt "truncated");
        let checksum = Lane64 (String.get_int64_be bytes p) in
        (row_offset, row_len, checksum, 0, p + 8)
      end
      else begin
        if p + 16 > limit then raise (Corrupt "truncated");
        let hi32 = u32_of_string bytes p in
        if hi32 > 0x1fffff then
          raise (Corrupt "offset overflow");
        let row_offset =
          (hi32 lsl 32) lor u32_of_string bytes (p + 4)
        in
        let row_len = u32_of_string bytes (p + 8) in
        let checksum, p =
          if si.si_covering then begin
            if p + 20 > limit then raise (Corrupt "truncated");
            let c = String.get_int64_be bytes (p + 12) in
            ((if si.si_lane then Lane64 c else Fnv64 c), p + 20)
          end
          else (Md5_prefix (String.sub bytes (p + 12) 4), p + 16)
        in
        if p + 4 > limit then raise (Corrupt "truncated");
        let seq = u32_of_string bytes p in
        (row_offset, row_len, checksum, seq, p + 4)
      end
    in
    let meta, p =
      if si.si_packed && want_meta then begin
        (* absolute metadata (the writer's shape) decodes
           directly; only a tag-10 delta field needs the
           restart-chain replay below *)
        let has_delta =
          let p = ref p in
          let found = ref false in
          for _ = 1 to si.si_meta_cols do
            if !p < limit && Char.code bytes.[!p] = 10 then
              found := true;
            p := skip_meta_cells_packed bytes !p limit 1
          done;
          !found
        in
        if not has_delta then begin
          let meta, end_pos =
            packed_meta_at bytes p limit si.si_meta_cols
              (Array.make si.si_meta_cols None)
          in
          (Some meta, end_pos)
        end
        else begin
        (* Int metadata may be delta-coded: replay the
           restart chain, keeping the last entry's meta *)
        let restart = i - (i mod 16) in
        let prev = Array.make si.si_meta_cols None in
        let meta = ref [] and end_pos = ref p in
        for j = restart to i do
          let jp =
            packed_key_end bytes
              (probe_entry_pos si packed_offsets bytes base
                 j)
              limit
          in
          let jp = uvarint_end_at bytes jp limit in
          let jp = uvarint_end_at bytes jp limit in
          if j = i then begin
            let m, jp =
              packed_meta_at bytes jp limit si.si_meta_cols prev
            in
            meta := m;
            end_pos := jp
          end
          else begin
            (* predecessor: update [prev] only, no list *)
            let p = ref jp in
            for m = 0 to si.si_meta_cols - 1 do
              if !p >= limit then
                raise (Corrupt "truncated");
              let tag = Char.code bytes.[!p] in
              if tag = 10 then begin
                let d =
                  zigzag_int64_at bytes (!p + 1) limit
                in
                p := uvarint_end64_at bytes (!p + 1) limit;
                prev.(m) <-
                  (match prev.(m) with
                   | Some base -> Some (Int64.add base d)
                   | None ->
                       raise
                         (Corrupt
                            "packed meta delta without base"))
              end
              else if tag >= 1 && tag <= 8 then begin
                if !p + 1 + tag > limit then
                  raise (Corrupt "truncated");
                prev.(m) <-
                  Some (compact_int_at bytes (!p + 1) tag);
                p := !p + 1 + tag
              end
              else begin
                prev.(m) <- None;
                p :=
                  skip_meta_cells_compact bytes !p limit 1
              end
            done
          end
        done;
        (Some !meta, !end_pos)
        end
      end
      else if si.si_covering && want_meta then begin
        let cur = { data = bytes; pos = p } in
        let meta =
          List.init si.si_meta_cols (fun _ ->
              if si.si_compact then get_cell_meta_compact cur
              else get_cell_meta cur)
        in
        if cur.pos > limit then
          raise (Corrupt "index entry out of range");
        (Some meta, cur.pos)
      end
      else if si.si_covering then
        ( None,
          if si.si_packed then
            skip_meta_cells_packed bytes p limit si.si_meta_cols
          else if si.si_compact then
            skip_meta_cells_compact bytes p limit si.si_meta_cols
          else skip_meta_cells bytes p limit si.si_meta_cols )
      else (None, p)
    in
    if row_len < 1 || row_len > max_record_bytes then
      raise (Corrupt "index row length out of range");
    if (not si.si_slim) && (not si.si_packed) && seq >= si.si_n
    then raise (Corrupt "index entry seq out of range");
    if p > limit then
      raise (Corrupt "index entry out of range");
    (match sink with
     | List_sink acc ->
         acc :=
           (Snap_row (row_offset, row_len, checksum), meta)
           :: !acc
     | Emit_sink (emit, ki) ->
         emit ki row_offset row_len checksum);
    probe_collect ~want_meta si blk key view packed_offsets
      bytes base limit count (i + 1) sink
    end
  end

(* Entries for [key] inside one verified block view,
   insertion order, each with covering metadata ([Some]
   non-key cells for a 'Z' segment when [want_meta],
   [None] for 'Y' or when the caller only needs the rows
   -- full-row probes skip metadata decoding, the block
   checksum having already covered those bytes).
   Phase 32: entry fields decode inline by position, no
   cursor record.  Raises [Corrupt]. *)
let probe_block_gen ~want_meta si blk key view sink =
  let bytes = view.bv_data in
  let base = view.bv_start in
  let limit = base + view.bv_len in
  if view.bv_len < 4 then
    raise (Corrupt "index block truncated");
  let count = u32_of_string bytes base in
  let table_entry =
    if si.si_packed then 1 else if si.si_slim then 2 else 4
  in
  if count < 1 || 4 + (table_entry * count) > view.bv_len then
    raise (Corrupt "index block entry count out of range");
  (* phase 38 'P': u8 entry-length table; entry positions
     are its prefix sums, computed once per probe *)
  let packed_offsets =
    if si.si_packed then
      match view.bv_offsets with
      | Some offsets -> offsets
      | None ->
          let offsets = Array.make count 0 in
          let pos = ref (4 + count) in
          for i = 0 to count - 1 do
            let len = Char.code bytes.[base + 4 + i] in
            if len < 1 then
              raise (Corrupt "packed entry length out of range");
            offsets.(i) <- !pos;
            pos := !pos + len
          done;
          if !pos > view.bv_len then
            raise (Corrupt "packed block length mismatch");
          view.bv_offsets <- Some offsets;
          offsets
    else [||]
  in
  (* packed keys may be delta-coded (Int keys only, tag
     10); a full compact key compares in place exactly
     as 'U', a delta key reconstructs from its restart
     (at most 16 steps), and a view probed twice caches
     every decoded key for O(1) warm compares *)
  if si.si_packed then begin
    view.bv_probes <- view.bv_probes + 1;
    if view.bv_probes >= 32 && view.bv_keys = None
       && (match blk.blk_first with Int _ -> true | _ -> false)
    then begin
      let keys = Array.make count Null in
      for i = 0 to count - 1 do
        keys.(i) <-
          packed_key_at bytes limit
            (probe_entry_pos si packed_offsets bytes base)
            blk.blk_first i
      done;
      view.bv_keys <- Some keys
    end
  end;
  (* leftmost entry with key >= [key]: one interpolation
     probe when the directory range estimates a position,
     binary search after that.  Phase 41: no (lo, hi)
     tuple and no found/i/more ref cells -- the collect
     loop is a recursion over (i, acc); this runs once
     per probed key in both chains. *)
  let start =
    let est = probe_estimate blk key count in
    if est >= 0 && count > 16 then begin
      let est = max 0 (min (count - 1) est) in
      if
        probe_compare_i si blk key view packed_offsets
          bytes base limit est
        < 0
      then
        probe_search si blk key view packed_offsets bytes
          base limit (est + 1) count
      else
        probe_search si blk key view packed_offsets bytes
          base limit 0 est
    end
    else
      probe_search si blk key view packed_offsets bytes base
        limit 0 count
  in
  probe_collect ~want_meta si blk key view packed_offsets
    bytes base limit count start sink

let probe_block ~want_meta si blk key view =
  let acc = ref [] in
  probe_block_gen ~want_meta si blk key view (List_sink acc);
  List.rev !acc

(* Fused batch probe of one block: matched entries go to
   [emit ki offset len checksum]; no entry list. *)
let probe_block_emit si blk key view ki emit =
  probe_block_gen ~want_meta:false si blk key view
    (Emit_sink (emit, ki))

(* Entries for [key] from a sorted segment, insertion
   order (duplicates carry ascending seq, including across
   block boundaries).  Raises [Corrupt] / [Unix_error]. *)
let sorted_probe ~want_meta db path frame_offset si key =
  let first, past = candidate_range si key in
  let acc = ref [] in
  for bi = first to past - 1 do
    let view =
      block_view_for_probe db path frame_offset si bi
    in
    acc := probe_block ~want_meta si si.si_blocks.(bi) key view :: !acc
  done;
  List.concat (List.rev !acc)


(* Phase 154: scan one lane64 segment frame streamed for
   an index-cache build, calling [add key row_offset
   row_len md5_prefix] per row in segment order.  The
   frame is checksum-verified through the bounded buffer
   first -- a corrupt segment fails before any entry is
   used, exactly as the whole-frame [read_frame_at] it
   replaces -- then rows are walked straight from the
   file through the same bounded buffer: cells before
   the key are skipped without allocating their text,
   the key cell is decoded, cells after it are not
   validated (as before), and every row byte tees into
   one reused row-sized buffer for the MD5-prefix entry
   checksum, so neither the raw frame string nor the
   payload copy is allocated.  Bounds, check order and
   messages mirror the whole-payload scan and the
   cursor cell decoders it uses. *)
let scan_segment_streamed fd seg col add =
  let head = stream_verify_frame fd seg.seg_offset seg.seg_len in
  if head = "" || (head.[0] <> 'T' && head.[0] <> 'S') then
    raise (Corrupt "bad segment record type");
  let compact = head.[0] = 'S' in
  let payload_len = seg.seg_len in
  let payload_start = seg.seg_offset + 4 in
  let buf = Bytes.create dir_stream_chunk in
  let buf_pos = ref 0 in
  let buf_len = ref 0 in
  let cur = ref 0 in
  (* row tee: [row_cap] is the current row length while
     its bytes pass (0 between rows); bytes past the row
     end -- a cell overrunning the row, rejected below
     exactly as the whole-payload scan rejects it -- are
     not teed *)
  let row_buf = ref (Bytes.create dir_stream_chunk) in
  let row_filled = ref 0 in
  let row_cap = ref 0 in
  let tee_slice s off n =
    let take = min n (!row_cap - !row_filled) in
    if take > 0 then begin
      if !row_filled + take > Bytes.length !row_buf then begin
        let grown =
          Bytes.create
            (max (!row_filled + take)
               (2 * Bytes.length !row_buf))
        in
        Bytes.blit !row_buf 0 grown 0 !row_filled;
        row_buf := grown
      end;
      Bytes.blit s off !row_buf !row_filled take;
      row_filled := !row_filled + take
    end
  in
  let need n =
    if n < 0 || !cur + n > payload_len then
      raise (Corrupt "truncated")
  in
  let refill () =
    let remaining = payload_len - !cur in
    if remaining <= 0 then raise (Corrupt "truncated");
    let want = min dir_stream_chunk remaining in
    ignore (Unix.lseek fd (payload_start + !cur) Unix.SEEK_SET);
    let rec go got =
      if got < want then begin
        let n = Unix.read fd buf got (want - got) in
        if n = 0 then raise (Corrupt "truncated");
        go (got + n)
      end
    in
    go 0;
    buf_pos := 0;
    buf_len := want
  in
  let byte () =
    need 1;
    if !buf_pos >= !buf_len then refill ();
    let b = Bytes.get buf !buf_pos in
    tee_slice buf !buf_pos 1;
    incr buf_pos;
    incr cur;
    b
  in
  (* consume [n] bytes without decoding them (skipped
     cell bodies and the row tail past the key) *)
  let consume n =
    need n;
    let left = ref n in
    while !left > 0 do
      if !buf_pos >= !buf_len then refill ();
      let take = min (!buf_len - !buf_pos) !left in
      tee_slice buf !buf_pos take;
      buf_pos := !buf_pos + take;
      cur := !cur + take;
      left := !left - take
    done
  in
  let bytes_exact n =
    need n;
    let out = Bytes.create n in
    let got = ref 0 in
    while !got < n do
      if !buf_pos >= !buf_len then refill ();
      let take = min (!buf_len - !buf_pos) (n - !got) in
      Bytes.blit buf !buf_pos out !got take;
      tee_slice buf !buf_pos take;
      buf_pos := !buf_pos + take;
      cur := !cur + take;
      got := !got + take
    done;
    Bytes.unsafe_to_string out
  in
  let u32 () =
    need 4;
    let v = ref 0 in
    for _ = 1 to 4 do
      v := (!v lsl 8) lor Char.code (byte ())
    done;
    if !v < 0 then raise (Corrupt "length overflow");
    !v
  in
  let uvarint () =
    let rec go shift acc =
      need 1;
      let b = Char.code (byte ()) in
      if shift > 63 || (shift = 63 && b > 1) then
        raise (Corrupt "varint overflow");
      let acc =
        Int64.logor acc
          (Int64.shift_left (Int64.of_int (b land 0x7f)) shift)
      in
      if b land 0x80 = 0 then acc else go (shift + 7) acc
    in
    go 0 0L
  in
  let skip_plain () =
    need 1;
    match byte () with
    | '\000' -> ()
    | '\001' ->
        need 8;
        consume 8
    | '\002' ->
        let n = u32 () in
        if n > max_cell_bytes then
          raise (Corrupt "cell over bound");
        need n;
        consume n
    | _ -> raise (Corrupt "bad cell tag")
  in
  let key_plain () =
    need 1;
    match byte () with
    | '\000' -> Null
    | '\001' ->
        need 8;
        let acc = ref 0L in
        for _ = 1 to 8 do
          acc :=
            Int64.logor (Int64.shift_left !acc 8)
              (Int64.of_int (Char.code (byte ())))
        done;
        Int !acc
    | '\002' ->
        let n = u32 () in
        need n;
        let s = bytes_exact n in
        if String.length s > max_cell_bytes then
          raise (Corrupt "cell over bound");
        Text s
    | _ -> raise (Corrupt "bad cell tag")
  in
  let skip_compact () =
    need 1;
    let tag = Char.code (byte ()) in
    if tag = 0 then ()
    else if tag >= 1 && tag <= 8 then begin
      need tag;
      consume tag
    end
    else if tag = 9 then begin
      let n = uvarint () in
      if n < 0L || n > Int64.of_int max_cell_bytes then
        raise (Corrupt "cell over bound");
      need (Int64.to_int n);
      consume (Int64.to_int n)
    end
    else if tag >= 16 then begin
      need (tag - 16);
      consume (tag - 16)
    end
    else raise (Corrupt "bad compact cell tag")
  in
  let key_compact () =
    need 1;
    let tag = Char.code (byte ()) in
    if tag = 0 then Null
    else if tag >= 1 && tag <= 8 then begin
      need tag;
      if tag <= 7 then begin
        let acc = ref 0 in
        let first = ref 0 in
        for k = 0 to tag - 1 do
          let b = Char.code (byte ()) in
          if k = 0 then first := b;
          acc := (!acc lsl 8) lor b
        done;
        let v =
          if !first >= 128 then !acc - (1 lsl (8 * tag))
          else !acc
        in
        Int (Int64.of_int v)
      end
      else begin
        let acc = ref 0L in
        for _ = 1 to 8 do
          acc :=
            Int64.logor (Int64.shift_left !acc 8)
              (Int64.of_int (Char.code (byte ())))
        done;
        Int !acc
      end
    end
    else if tag = 9 then begin
      let n = uvarint () in
      if n < 0L || n > Int64.of_int max_cell_bytes then
        raise (Corrupt "cell over bound");
      let n = Int64.to_int n in
      need n;
      Text (bytes_exact n)
    end
    else if tag >= 16 then begin
      let n = tag - 16 in
      need n;
      Text (bytes_exact n)
    end
    else raise (Corrupt "bad compact cell tag")
  in
  ignore (byte ());
  let n = u32 () in
  if n <> seg.seg_rows then
    raise (Corrupt "segment row count mismatch");
  for _ = 1 to n do
    let len =
      if compact then begin
        let v = uvarint () in
        if v < 0L || v > Int64.of_int max_record_bytes then
          raise (Corrupt "segment row length out of range");
        Int64.to_int v
      end
      else u32 ()
    in
    let start = !cur in
    need len;
    row_cap := len;
    row_filled := 0;
    for _ = 1 to col do
      if compact then skip_compact () else skip_plain ()
    done;
    let key = if compact then key_compact () else key_plain () in
    if !cur > start + len then
      raise (Corrupt "segment row length mismatch");
    consume (start + len - !cur);
    row_cap := 0;
    let md5pre =
      String.sub (Digest.subbytes !row_buf 0 len) 0 4
    in
    add key (seg.seg_offset + 4 + start) len md5pre
  done;
  if !cur <> payload_len then
    raise (Corrupt "trailing bytes in segment")

(* Build (or return) the in-memory key -> entries map.
   Sources, cheapest first: the persisted index segment
   (entries point into the snapshot file); a segment scan of
   a still-lazy table (key cells only, rows stay on disk);
   the materialized rows.  Phase 27: snapshot entries are
   reconciled with the overlay (replaced rows re-keyed by
   their new key cell, tombstones dropped, cold-inserted
   rows appended), and a [snap_stale] table never trusts
   the persisted segment. *)
let index_cache_classified db ki t col =
  match ki.ki_cache with
  | Some cache -> Ok cache
  | None -> (
      try
        let cache = Hashtbl.create (max 1024 (t.row_count * 2)) in
        (* multiple bindings per key, newest first;
           [lookup_by] reverses find_all to insertion order *)
        let add key entry = Hashtbl.add cache key entry in
        let add_snap key offset entry =
          match Hashtbl.find_opt t.ov_replaced offset with
          | Some (Some row) -> (
              match List.nth_opt row col with
              | Some new_key -> add new_key (Overlay_row (offset, row))
              | None -> raise (Corrupt "overlay row width mismatch"))
          | Some None -> ()
          | None -> add key entry
        in
        if t.snap_stale && t.snap <> None then
          (match materialize_classified t with
           | Ok () -> ()
           | Error e -> raise (Classified_error e));
        (match (ki.ki_snap, db.base_path) with
         | Some (offset, len), Some path when not t.snap_stale ->
             let fd = base_fd db path in
             let payload = read_frame_at db.base_format fd offset len in
             if payload = "" then
               raise (Corrupt "bad index record type");
             if
               payload.[0] = 'Y' || payload.[0] = 'Z'
               || payload.[0] = 'W' || payload.[0] = 'V'
               || payload.[0] = 'U' || payload.[0] = 'P'
             then begin
               (* phase 28/29 sorted segment, full parse (overlay
                  reconciliation): entries arrive in (key,
                  seq) order, so per-key insertion order is
                  preserved by the same add/reverse rule *)
               let si, _ =
                 parse_sorted_header payload ki
                   (String.length payload)
               in
               ki.ki_sorted <- Some si;
               let total = ref 0 in
               Array.iter
                 (fun blk ->
                   let cur =
                     { data = payload; pos = blk.blk_offset }
                   in
                   let count = get_u32 cur in
                   let table_entry =
                     if si.si_packed then 1
                     else if si.si_slim then 2
                     else 4
                   in
                   if
                     count < 1
                     || blk.blk_offset + 4 + (table_entry * count)
                        > blk.blk_offset + blk.blk_len
                   then
                     raise
                       (Corrupt
                          "index block entry count out of range");
                   let offsets =
                     if si.si_packed then begin
                       let offsets = Array.make count 0 in
                       let pos = ref (4 + count) in
                       for i = 0 to count - 1 do
                         need cur 1;
                         let len = Char.code payload.[cur.pos] in
                         cur.pos <- cur.pos + 1;
                         if len < 1 then
                           raise
                             (Corrupt
                                "packed entry length out of \
                                 range");
                         offsets.(i) <- !pos;
                         pos := !pos + len
                       done;
                       if !pos > blk.blk_len then
                         raise
                           (Corrupt
                              "packed block length mismatch");
                       offsets
                     end
                     else
                       Array.init count (fun _ ->
                           if si.si_slim then begin
                             need cur 2;
                             let v =
                               (Char.code payload.[cur.pos] lsl 8)
                               lor Char.code payload.[cur.pos + 1]
                             in
                             cur.pos <- cur.pos + 2;
                             v
                           end
                           else get_u32 cur)
                   in
                   let prev_offset = ref 0 in
                   Array.iteri
                     (fun entry_i rel ->
                       if
                         rel < 4 + (table_entry * count)
                         || rel >= blk.blk_len
                       then
                         raise
                           (Corrupt "index entry out of range");
                       cur.pos <- blk.blk_offset + rel;
                       let key =
                         if
                           si.si_packed
                           && cur.pos < String.length payload
                           && Char.code payload.[cur.pos] = 10
                         then begin
                           cur.pos <- cur.pos + 1;
                           match blk.blk_first with
                           | Int base ->
                               Int
                                 (Int64.add base (get_zigzag cur))
                           | _ ->
                               raise
                                 (Corrupt
                                    "packed key delta without \
                                     base")
                         end
                         else if si.si_compact then
                           get_cell_compact cur
                         else get_cell cur
                       in
                       let row_offset, row_len, checksum, seq =
                         if si.si_packed then begin
                           let row_offset =
                             if entry_i mod 16 = 0 then begin
                               let v = get_uvarint cur in
                               if v < 0L
                                  || v > 0x3fffffffffffffffL
                               then
                                 raise
                                   (Corrupt
                                      "index row offset out of \
                                       range");
                               Int64.to_int v
                             end
                             else
                               !prev_offset
                               + Int64.to_int (get_zigzag cur)
                           in
                           if row_offset < 0 then
                             raise
                               (Corrupt
                                  "index row offset out of range");
                           prev_offset := row_offset;
                           let row_len64 = get_uvarint cur in
                           if row_len64 > 0x7fffffffL then
                             raise
                               (Corrupt
                                  "index row length out of range");
                           ( row_offset,
                             Int64.to_int row_len64,
                             Chunk64, 0 )
                         end
                         else if si.si_compact then begin
                           let row_offset =
                             if entry_i mod 16 = 0 then begin
                               let v = get_uvarint cur in
                               if v < 0L
                                  || v > 0x3fffffffffffffffL
                               then
                                 raise
                                   (Corrupt
                                      "index row offset out of \
                                       range");
                               Int64.to_int v
                             end
                             else
                               !prev_offset
                               + Int64.to_int (get_zigzag cur)
                           in
                           if row_offset < 0 then
                             raise
                               (Corrupt
                                  "index row offset out of range");
                           prev_offset := row_offset;
                           let row_len64 = get_uvarint cur in
                           if row_len64 > 0x7fffffffL then
                             raise
                               (Corrupt
                                  "index row length out of range");
                           need cur 8;
                           let c =
                             String.get_int64_be payload cur.pos
                           in
                           cur.pos <- cur.pos + 8;
                           ( row_offset,
                             Int64.to_int row_len64,
                             Lane64 c, 0 )
                         end
                         else if si.si_slim then begin
                           let row_offset = get_u32 cur in
                           let row_len64 = get_uvarint cur in
                           if row_len64 > 0x7fffffffL then
                             raise
                               (Corrupt
                                  "index row length out of range");
                           need cur 8;
                           let c =
                             String.get_int64_be payload cur.pos
                           in
                           cur.pos <- cur.pos + 8;
                           ( row_offset,
                             Int64.to_int row_len64,
                             Lane64 c, 0 )
                         end
                         else begin
                           let row_offset = get_u64 cur in
                           let row_len = get_u32 cur in
                           let checksum =
                             if si.si_covering then begin
                               need cur 8;
                               let c =
                                 String.get_int64_be payload
                                   cur.pos
                               in
                               cur.pos <- cur.pos + 8;
                               if si.si_lane then Lane64 c
                               else Fnv64 c
                             end
                             else begin
                               need cur 4;
                               let c =
                                 String.sub payload cur.pos 4
                               in
                               cur.pos <- cur.pos + 4;
                               Md5_prefix c
                             end
                           in
                           let seq = get_u32 cur in
                           (row_offset, row_len, checksum, seq)
                         end
                       in
                       if si.si_covering then
                         if si.si_packed then
                           cur.pos <-
                             skip_meta_cells_packed payload cur.pos
                               (blk.blk_offset + blk.blk_len)
                               si.si_meta_cols
                         else
                           for _ = 1 to si.si_meta_cols do
                             ignore
                               (if si.si_compact then
                                  get_cell_meta_compact cur
                                else get_cell_meta cur)
                           done;
                       if
                         row_len < 1
                         || row_len > max_record_bytes
                       then
                         raise
                           (Corrupt
                              "index row length out of range");
                       if
                         (not si.si_slim) && (not si.si_packed)
                         && seq >= si.si_n
                       then
                         raise
                           (Corrupt
                              "index entry seq out of range");
                       if
                         cur.pos
                         > blk.blk_offset + blk.blk_len
                       then
                         raise
                           (Corrupt "index entry out of range");
                       incr total;
                       add_snap key row_offset
                         (Snap_row (row_offset, row_len, checksum)))
                     offsets)
                 si.si_blocks;
               if !total <> si.si_n then
                 raise (Corrupt "index entry count mismatch")
             end
             else if payload.[0] = 'X' then begin
               let cur = { data = payload; pos = 1 } in
               if get_str cur <> ki.ki_table
                  || get_str cur <> ki.ki_column
               then raise (Corrupt "index segment mismatch");
               let n = get_u32 cur in
               if n > max_rows then
                 raise (Corrupt "index over row bound");
               for _ = 1 to n do
                 let key = get_cell cur in
                 let row_offset = get_u64 cur in
                 let row_len = get_u32 cur in
                 need cur 4;
                 let md5pre = String.sub cur.data cur.pos 4 in
                 cur.pos <- cur.pos + 4;
                 if row_len < 1 || row_len > max_record_bytes then
                   raise (Corrupt "index row length out of range");
                 add_snap key row_offset
                   (Snap_row
                      (row_offset, row_len, Md5_prefix md5pre))
               done;
               if cur.pos <> String.length payload then
                 raise (Corrupt "trailing bytes in index segment")
             end
             else raise (Corrupt "bad index record type")
         | _ -> (
             match t.snap with
             | Some st ->
                 let fd = base_fd db st.st_path in
                 Array.iter
                   (fun seg ->
                     (* phase 154: lane64 segment frames
                        verify and scan streamed; the
                        MD5-trailer format keeps the
                        whole-frame read, uncounted *)
                     if st.st_format >= 4 then begin
                       scan_segment_streamed fd seg col
                         (fun key offset len md5pre ->
                           add_snap key offset
                             (Snap_row
                                (offset, len, Md5_prefix md5pre)));
                       ki.ki_cache_streamed_bytes <-
                         ki.ki_cache_streamed_bytes + seg.seg_len
                     end
                     else begin
                     let payload =
                       read_frame_at st.st_format fd seg.seg_offset seg.seg_len
                     in
                     if
                       payload = ""
                       || (payload.[0] <> 'T'
                           && payload.[0] <> 'S')
                     then
                       raise (Corrupt "bad segment record type");
                     let compact = payload.[0] = 'S' in
                     let cur = { data = payload; pos = 1 } in
                     let n = get_u32 cur in
                     if n <> seg.seg_rows then
                       raise (Corrupt "segment row count mismatch");
                     for _ = 1 to n do
                       let len =
                         if compact then begin
                           let v = get_uvarint cur in
                           if v < 0L
                              || v
                                 > Int64.of_int
                                     max_record_bytes
                           then
                             raise
                               (Corrupt
                                  "segment row length out of \
                                   range");
                           Int64.to_int v
                         end
                         else get_u32 cur
                       in
                       let start = cur.pos in
                       need cur len;
                       for _ = 1 to col do
                         if compact then skip_cell_compact cur
                         else skip_cell cur
                       done;
                       let key =
                         if compact then get_cell_compact cur
                         else get_cell cur
                       in
                       if cur.pos > start + len then
                         raise
                           (Corrupt "segment row length mismatch");
                       cur.pos <- start + len;
                       let md5pre =
                         String.sub
                           (Digest.substring payload start len) 0 4
                       in
                       add_snap key (seg.seg_offset + 4 + start)
                         (Snap_row
                            ( seg.seg_offset + 4 + start, len,
                              Md5_prefix md5pre ))
                     done;
                     if cur.pos <> String.length payload then
                       raise (Corrupt "trailing bytes in segment")
                     end)
                   st.st_segments
             | None ->
                 (* newest first: prepending yields insertion
                    order after the rev below only if we walk
                    oldest first, so walk the reversed list *)
                 List.iter
                   (fun row ->
                     match List.nth_opt row col with
                     | Some key -> add key (Live_row row)
                     | None -> ())
                   (List.rev t.rows)));
        (* cold-inserted overlay rows sort after snapshot rows *)
        if t.snap <> None then
          List.iter
            (fun row ->
              match List.nth_opt row col with
              | Some key -> add key (Live_row row)
              | None -> raise (Corrupt "overlay row width mismatch"))
            (List.rev t.ov_inserted);
        ki.ki_cache <- Some cache;
        Ok cache
      with
      | Classified_error e -> Error e
      | Corrupt msg ->
          Error (classified Corrupt_file ("corrupt db file: " ^ msg))
      | Unix.Unix_error (e, _, _) ->
          Error (classified Io_error ("load: " ^ Unix.error_message e)))

let index_cache db ki t col =
  Result.map_error classified_error_to_string
    (index_cache_classified db ki t col)


(* Phase 35: merge the overlay into probed snapshot
   entries for [key], instead of building the full hash
   cache whenever the overlay is non-empty.  [changed_in]
   is every replacement row whose key cell (at [col])
   equals [key], sorted by snapshot offset; [inserted] is
   the cold-inserted rows matching [key], insertion order.
   A probed entry whose offset the overlay replaced keeps
   its snapshot position with the replacement row (or
   drops, when tombstoned or re-keyed away); a replacement
   re-keyed *into* [key] merges in by offset (snapshot
   offsets increase with insertion order, as do probed
   entries for one key); cold-inserted rows sort after
   snapshot rows, exactly as the hash-cache build ordered
   them.  Cost is the probe plus the overlay scan that
   produced [changed_in]/[inserted] -- never table size.
   Overlay rows carry no covering metadata ([None]), so
   metadata callers derive it from the row itself.
   Raises [Corrupt] on an overlay row of the wrong width,
   matching the hash-cache build. *)
let overlay_merge_with t col key changed_in inserted snap_entries =
  if not (overlay_nonempty t) then snap_entries
  else begin
    let snap_offsets = Hashtbl.create 16 in
    List.iter
      (fun (entry, _) ->
        match entry with
        | Snap_row (offset, _, _) ->
            Hashtbl.replace snap_offsets offset ()
        | Live_row _ | Overlay_row _ -> ())
      snap_entries;
    let changed_in =
      List.filter
        (fun (offset, _) -> not (Hashtbl.mem snap_offsets offset))
        changed_in
    in
    let rec merge changed = function
      | [] ->
          List.map
            (fun (offset, row) -> (Overlay_row (offset, row), None))
            changed
      | (entry, meta) :: rest ->
          let offset_opt =
            match entry with
            | Snap_row (offset, _, _) -> Some offset
            | Overlay_row (offset, _) -> Some offset
            | Live_row _ -> None
          in
          let rec emit_before changed acc =
            match (changed, offset_opt) with
            | (offset, row) :: cs, Some here when offset < here ->
                emit_before cs ((Overlay_row (offset, row), None) :: acc)
            | _ -> (changed, List.rev acc)
          in
          let changed, before = emit_before changed [] in
          let here =
            match entry with
            | Snap_row (offset, _, _) -> (
                match Hashtbl.find_opt t.ov_replaced offset with
                | Some (Some row) ->
                    if List.length row <> List.length t.columns then
                      raise (Corrupt "overlay row width mismatch")
                    else if List.nth_opt row col = Some key then
                      [ (Overlay_row (offset, row), None) ]
                    else []
                | Some None -> []
                | None -> [ (entry, meta) ])
            | Live_row _ | Overlay_row _ -> [ (entry, meta) ]
          in
          before @ here @ merge changed rest
    in
    merge changed_in snap_entries
    @ List.map (fun row -> (Live_row row, None)) inserted
  end

(* Overlay rows matching [key] by scanning the overlay
   (single-key path; the batch path groups once, below). *)
let overlay_matches_scan t col key =
  let changed_in = ref [] in
  Hashtbl.iter
    (fun offset replacement ->
      match replacement with
      | Some row ->
          if List.length row <> List.length t.columns then
            raise (Corrupt "overlay row width mismatch")
          else if List.nth_opt row col = Some key then
            changed_in := (offset, row) :: !changed_in
      | None -> ())
    t.ov_replaced;
  let inserted =
    List.filter
      (fun row ->
        if List.length row <> List.length t.columns then
          raise (Corrupt "overlay row width mismatch")
        else List.nth_opt row col = Some key)
      (List.rev t.ov_inserted)
  in
  ( List.sort (fun (a, _) (b, _) -> compare a b) !changed_in,
    inserted )

(* Overlay rows grouped by key cell, built once per batch
   lookup so a large batch over a non-empty overlay scans
   the overlay once, not once per key. *)
let overlay_grouped t col =
  let changed = Hashtbl.create 64 in
  Hashtbl.iter
    (fun offset replacement ->
      match replacement with
      | Some row -> (
          if List.length row <> List.length t.columns then
            raise (Corrupt "overlay row width mismatch");
          match List.nth_opt row col with
          | Some key ->
              let prev =
                Option.value ~default:[] (Hashtbl.find_opt changed key)
              in
              Hashtbl.replace changed key ((offset, row) :: prev)
          | None -> raise (Corrupt "overlay row width mismatch"))
      | None -> ())
    t.ov_replaced;
  Hashtbl.iter
    (fun key rows ->
      Hashtbl.replace changed key
        (List.sort (fun (a, _) (b, _) -> compare a b) rows))
    changed;
  let inserted = Hashtbl.create 64 in
  List.iter
    (fun row ->
      if List.length row <> List.length t.columns then
        raise (Corrupt "overlay row width mismatch");
      match List.nth_opt row col with
      | Some key ->
          let prev =
            Option.value ~default:[] (Hashtbl.find_opt inserted key)
          in
          Hashtbl.replace inserted key (row :: prev)
      | None -> raise (Corrupt "overlay row width mismatch"))
    (List.rev t.ov_inserted);
  Hashtbl.iter
    (fun key rows -> Hashtbl.replace inserted key (List.rev rows))
    inserted;
  (changed, inserted)

(* Phase 35 introspection: is the full in-memory hash
   cache built for this declared index?  Cold probe and
   overlay-merged lookups leave it unbuilt. *)
let index_cache_built db table column =
  match find_index db table column with
  | Some ki -> ki.ki_cache <> None
  | None -> false

(* Phase 154 introspection: segment payload bytes this
   index's cache builds have scanned streamed on this db
   value (0 for an undeclared index, a cache that was
   never built, or a build the whole-frame path served);
   asking never reads the file. *)
let index_cache_streamed_bytes db table column =
  match find_index db table column with
  | Some ki -> ki.ki_cache_streamed_bytes
  | None -> 0

(* Phase 37 introspection: index blocks currently cached
   in the descriptor arena (0 when no descriptor has been
   parsed yet; asking never reads the file). *)
let index_blocks_cached db table column =
  match find_index db table column with
  | Some { ki_sorted = Some si; _ } ->
      Hashtbl.length si.si_block_cache
  | _ -> 0

(* Phase 37 explicit index prefetch: bulk-fill the
   persisted sorted segment for [(table, column)] into
   its arena in one sequential read, ahead of a walk the
   caller knows is coming (a reverse-closure BFS over an
   adjacency index, a scattered batch).  Views stay
   unverified until first touch, exactly like the
   adaptive bulk fill: a corrupt untouched block neither
   fails the prefetch nor answers a key, and the key that
   reaches it still errors.  Returns the number of blocks
   cached.  [Ok 0] when there is nothing persisted to
   prefetch (live table, stale snapshot, 'X' segment, or
   an index larger than the arena cap -- probes then take
   the per-block path as before); [Error] only for an
   undeclared index or a corrupt directory.  Lookup
   semantics are unchanged with or without it. *)
let prefetch_index_classified db table column =
  match find_index db table column with
  | None ->
      Error
        (classified Other_error
           ("no declared index on " ^ table ^ "." ^ column
            ^ " (create_index first)"))
  | Some ki -> (
      match (ki.ki_snap, db.base_path, find_table db table) with
      | Some (offset, len), Some path, Some t
        when not t.snap_stale -> (
          try
            match sorted_descriptor db ki path offset len with
            | None -> Ok 0
            | Some si ->
                if
                  Hashtbl.length si.si_block_cache
                  >= Array.length si.si_blocks
                then Ok (Array.length si.si_blocks)
                else if
                  si.si_total_block_bytes > block_arena_cap
                  || Array.length si.si_blocks > block_cache_cap
                then Ok (Hashtbl.length si.si_block_cache)
                else if bulk_fill_arena db path offset si then
                  Ok (Hashtbl.length si.si_block_cache)
                else Ok (Hashtbl.length si.si_block_cache)
          with
          | Classified_error e -> Error e
          | Corrupt msg ->
              Error
                (classified Corrupt_file ("corrupt db file: " ^ msg))
          | Unix.Unix_error (e, _, _) ->
              Error
                (classified Io_error
                   ("load: " ^ Unix.error_message e)))
      | _ -> Ok 0)

let prefetch_index db table column =
  Result.map_error classified_error_to_string
    (prefetch_index_classified db table column)

(* Entries for one [key], insertion order.  Phase 28: a
   clean snapshot (no overlay, segment not stale) with a
   sorted 'Y' segment answers by directory + block binary
   search, decoding only matching entries -- the cold
   single-row lookup/update path never parses the whole
   index.  Phase 35: a non-empty overlay merges into the
   probed entries ([overlay_merge_with]) on the same
   path, so a cold update followed by a lookup still
   never builds the hash cache.  Anything else (stale
   segment, phase-25 'X' segment, live table) goes through
   the full hash cache exactly as before; once that cache
   exists it is maintained entry by entry and wins. *)
(* Entries with covering metadata when the probe path
   served them ([Some] non-key cells from a 'Z' segment);
   the hash-cache path carries no metadata ([None]) and
   metadata callers fall back to the row itself. *)
let index_entries_meta_for_key_classified ~want_meta db ki t col key =
  match ki.ki_cache with
  | Some cache ->
      Ok
        (List.map
           (fun entry -> (entry, None))
           (List.rev (Hashtbl.find_all cache key)))
  | None -> (
      let from_cache () =
        Result.map
          (fun cache ->
            List.map
              (fun entry -> (entry, None))
              (List.rev (Hashtbl.find_all cache key)))
          (index_cache_classified db ki t col)
      in
      match (ki.ki_snap, db.base_path) with
      | Some (offset, len), Some path when not t.snap_stale -> (
          try
            match sorted_descriptor db ki path offset len with
            | Some si ->
                let probed =
                  sorted_probe ~want_meta db path offset si key
                in
                let changed_in, inserted =
                  if overlay_nonempty t then
                    overlay_matches_scan t col key
                  else ([], [])
                in
                Ok
                  (overlay_merge_with t col key changed_in inserted
                     probed)
            | None -> from_cache ()
          with
          | Classified_error e -> Error e
          | Corrupt msg ->
              Error
                (classified Corrupt_file ("corrupt db file: " ^ msg))
          | Unix.Unix_error (e, _, _) ->
              Error
                (classified Io_error
                   ("load: " ^ Unix.error_message e)))
      | _ -> from_cache ())

let index_entries_meta_for_key ~want_meta db ki t col key =
  Result.map_error classified_error_to_string
    (index_entries_meta_for_key_classified ~want_meta db ki t col key)

let index_entries_for_key_classified db ki t col key =
  Result.map
    (List.map fst)
    (index_entries_meta_for_key_classified ~want_meta:false db ki t
       col key)

let index_entries_for_key db ki t col key =
  Result.map_error classified_error_to_string
    (index_entries_for_key_classified db ki t col key)

(* Phase 31 batch probe over a clean sorted segment: keys
   are grouped by candidate index block, each needed block
   is read (phase 32: into the index arena, cached for
   later probes) and verified once, and every key in the
   group is probed inside it -- instead
   of one probe call per key re-walking the directory and
   block cache.  Keys whose candidate range spans several
   blocks (duplicate keys across a boundary) and keys with
   no candidate block take the per-key [sorted_probe] path.
   Phase 35: a non-empty overlay merges into each key's
   probed entries (grouped once for the batch).  Returns
   [None] when the batch path does not apply (no
   persisted sorted segment, stale
   snapshot, or a hash cache already built); the caller
   then probes per key exactly as before.  A corrupt block
   anywhere a key reaches fails the whole batch, matching
   single-key semantics. *)
(* Phase 40 bucketed key indices by candidate block
   instead of sorting (block, key) pairs; phase 41
   counting-sorts them into one int array (assign: block
   per key, -1 = no candidate block, -2 = duplicate span
   across blocks, take the per-key fallback) instead of
   a cons list per block.  Blocks are visited in
   directory order, keys in key order within a block;
   results are per key either way.  Returns (assign,
   order, block_starts): block [bi]'s key indices are
   [order.(block_starts.(bi) .. block_starts.(bi+1))]. *)
let batch_buckets si keys_arr =
  let n = Array.length keys_arr in
  let blocks = si.si_blocks in
  let n_blocks = Array.length blocks in
  let assign = Array.make n (-1) in
  let block_counts = Array.make n_blocks 0 in
  for i = 0 to n - 1 do
    let key = keys_arr.(i) in
    let first = candidate_first si key in
    if
      first >= n_blocks
      || compare_cell blocks.(first).blk_first key > 0
    then ()
    else if
      first + 1 < n_blocks
      && compare_cell blocks.(first + 1).blk_first key <= 0
    then assign.(i) <- -2
    else begin
      assign.(i) <- first;
      block_counts.(first) <- block_counts.(first) + 1
    end
  done;
  (* prefix sums; [block_counts] is reused as fill cursor *)
  let block_starts = Array.make (n_blocks + 1) 0 in
  for bi = 0 to n_blocks - 1 do
    block_starts.(bi + 1) <-
      block_starts.(bi) + block_counts.(bi);
    block_counts.(bi) <- block_starts.(bi)
  done;
  let order = Array.make block_starts.(n_blocks) 0 in
  for i = 0 to n - 1 do
    let bi = assign.(i) in
    if bi >= 0 then begin
      order.(block_counts.(bi)) <- i;
      block_counts.(bi) <- block_counts.(bi) + 1
    end
  done;
  (assign, order, block_starts)

let batch_index_entries_classified ~want_meta db ki t col keys_arr =
  match (ki.ki_cache, ki.ki_snap, db.base_path) with
  | None, Some (offset, len), Some path when not t.snap_stale -> (
      try
        match sorted_descriptor db ki path offset len with
        | None -> None
        | Some si ->
            let n = Array.length keys_arr in
            let results = Array.make n [] in
            let blocks = si.si_blocks in
            let n_blocks = Array.length blocks in
            let assign, order, block_starts =
              batch_buckets si keys_arr
            in
            for bi = 0 to n_blocks - 1 do
              let lo = block_starts.(bi) in
              let hi = block_starts.(bi + 1) in
              if lo < hi then begin
                let view =
                  block_view_for_probe db path offset si bi
                in
                for k = lo to hi - 1 do
                  let i = order.(k) in
                  results.(i) <-
                    probe_block ~want_meta si blocks.(bi)
                      keys_arr.(i) view
                done
              end
            done;
            for i = 0 to n - 1 do
              if assign.(i) = -2 then
                results.(i) <-
                  sorted_probe ~want_meta db path offset si
                    keys_arr.(i)
            done;
            if overlay_nonempty t then begin
              let changed_tbl, inserted_tbl = overlay_grouped t col in
              for i = 0 to n - 1 do
                let key = keys_arr.(i) in
                let changed_in =
                  Option.value ~default:[]
                    (Hashtbl.find_opt changed_tbl key)
                in
                let inserted =
                  Option.value ~default:[]
                    (Hashtbl.find_opt inserted_tbl key)
                in
                results.(i) <-
                  overlay_merge_with t col key changed_in inserted
                    results.(i)
              done
            end;
            Some (Ok results)
      with
      | Classified_error e -> Some (Error e)
      | Corrupt msg ->
          Some
            (Error
               (classified Corrupt_file ("corrupt db file: " ^ msg)))
      | Unix.Unix_error (e, _, _) ->
          Some
            (Error
               (classified Io_error
                  ("load: " ^ Unix.error_message e))))
  | _ -> None

let batch_index_entries ~want_meta db ki t col keys_arr =
  Option.map
    (Result.map_error classified_error_to_string)
    (batch_index_entries_classified ~want_meta db ki t col keys_arr)


(* Phase 41 fused batch probe: same applicability and
   block grouping as [batch_index_entries], but matched
   entries are emitted straight to the caller's fetch
   arrays ([emit ki offset len checksum], entry order
   per key preserved) instead of building per-key entry
   lists the caller then walks twice (count kinds, fill
   fetches).  Only for a clean segment with an empty
   overlay -- every entry is then a snapshot row; with
   an overlay, a hash cache, or no sorted segment it
   returns [None] and the caller takes the general path
   with identical semantics.  A corrupt block anywhere a
   key reaches fails the whole batch. *)
let batch_probe_emit_classified db ki t keys_arr emit =
  match (ki.ki_cache, ki.ki_snap, db.base_path) with
  | None, Some (offset, len), Some path
    when (not t.snap_stale) && not (overlay_nonempty t) -> (
      try
        match sorted_descriptor db ki path offset len with
        | None -> None
        | Some si ->
            let n = Array.length keys_arr in
            let blocks = si.si_blocks in
            let n_blocks = Array.length blocks in
            let assign, order, block_starts =
              batch_buckets si keys_arr
            in
            for bi = 0 to n_blocks - 1 do
              let lo = block_starts.(bi) in
              let hi = block_starts.(bi + 1) in
              if lo < hi then begin
                let view =
                  block_view_for_probe db path offset si bi
                in
                for k = lo to hi - 1 do
                  let i = order.(k) in
                  probe_block_emit si blocks.(bi) keys_arr.(i)
                    view i emit
                done
              end
            done;
            for i = 0 to n - 1 do
              if assign.(i) = -2 then
                List.iter
                  (function
                    | Snap_row (off, len, checksum), _ ->
                        emit i off len checksum
                    | Live_row _, _ | Overlay_row _, _ ->
                        raise
                          (Corrupt
                             "batch probe entry shape"))
                  (sorted_probe ~want_meta:false db path
                     offset si keys_arr.(i))
            done;
            Some (Ok ())
      with
      | Classified_error e -> Some (Error e)
      | Corrupt msg ->
          Some
            (Error
               (classified Corrupt_file ("corrupt db file: " ^ msg)))
      | Unix.Unix_error (e, _, _) ->
          Some
            (Error
               (classified Io_error
                  ("load: " ^ Unix.error_message e))))
  | _ -> None

let batch_probe_emit db ki t keys_arr emit =
  Option.map
    (Result.map_error classified_error_to_string)
    (batch_probe_emit_classified db ki t keys_arr emit)


(* Verify a fetched snapshot row against the index
   checksum (MD5 prefix for 'X'/'Y', FNV-1a 64 for 'Z')
   and parse it, checking the key cell itself.  Phase 31:
   the row is a subrange of [data] (its own read, or a
   coalesced batch span parsed in place), the checksum is
   compared as an integer over that subrange, and cells
   decode inline with the same bounds, cell-size and
   length checks [get_row] made.  Raises [Corrupt]. *)
(* Phase 37: [compact] selects the 'S' serial-type row
   encoding (DUCKDB5 base files); older bases keep the
   fixed-width cell encoding.  The checksum rule is the
   same either way: verify the whole row bytes first. *)
(* Phase 40: row-cell decode at top level (the closure
   form allocated an environment per fetched row) and
   the end-position check folded in, so no (row, end)
   tuple is built.  Bounds, cell-size and length checks
   identical to the closure form.
   Phase 41: build the row list forward (depth is the
   column count, bounded by [max_columns]) instead of
   consing onto an accumulator and reversing it -- the
   accumulator form allocated every cons cell twice,
   on every fetched row in both the single and batch
   chains. *)
let rec parse_cells_go ~compact data stop i p =
  if i = 0 then begin
    if p <> stop then
      raise (Corrupt "index row length mismatch");
    []
  end
  else if p >= stop then raise (Corrupt "truncated")
  else if compact then begin
    let tag = Char.code data.[p] in
    if tag = 0 then
      Null :: parse_cells_go ~compact data stop (i - 1) (p + 1)
    else if tag >= 1 && tag <= 8 then begin
      if p + 1 + tag > stop then raise (Corrupt "truncated");
      Int (compact_int_at data (p + 1) tag)
      :: parse_cells_go ~compact data stop (i - 1) (p + 1 + tag)
    end
    else if tag = 9 then begin
      let n = uvarint_value_at data (p + 1) stop in
      let start = uvarint_end_at data (p + 1) stop in
      if n > max_cell_bytes then
        raise (Corrupt "cell over bound");
      if start + n > stop then raise (Corrupt "truncated");
      Text (String.sub data start n)
      :: parse_cells_go ~compact data stop (i - 1) (start + n)
    end
    else if tag >= 16 then begin
      let n = tag - 16 in
      if p + 1 + n > stop then raise (Corrupt "truncated");
      Text (String.sub data (p + 1) n)
      :: parse_cells_go ~compact data stop (i - 1) (p + 1 + n)
    end
    else raise (Corrupt "bad compact cell tag")
  end
  else
    match data.[p] with
    | '\000' ->
        Null :: parse_cells_go ~compact data stop (i - 1) (p + 1)
    | '\001' ->
        if p + 9 > stop then raise (Corrupt "truncated");
        Int (String.get_int64_be data (p + 1))
        :: parse_cells_go ~compact data stop (i - 1) (p + 9)
    | '\002' ->
        if p + 5 > stop then raise (Corrupt "truncated");
        let n = u32_of_string data (p + 1) in
        if n > max_cell_bytes then
          raise (Corrupt "cell over bound");
        if p + 5 + n > stop then raise (Corrupt "truncated");
        Text (String.sub data (p + 5) n)
        :: parse_cells_go ~compact data stop (i - 1) (p + 5 + n)
    | _ -> raise (Corrupt "bad cell tag")

let rec row_key_matches row col key =
  match row with
  | [] -> false
  | cell :: rest ->
      if col = 0 then cell = key
      else row_key_matches rest (col - 1) key

let parse_snap_row_at ~compact t col key data pos len checksum =
  let expected_hex, actual_hex, checksum_ok =
    match checksum with
    | Md5_prefix pre ->
        let actual =
          String.sub (Digest.substring data pos len) 0 4
        in
        (hex_of_string pre, hex_of_string actual, actual = pre)
    | Fnv64 expected ->
        let actual = fnv1a64_sub data pos len in
        (hex_of_int64 expected, hex_of_int64 actual, actual = expected)
    | Lane64 expected ->
        let actual = lane64_sub data pos len in
        (hex_of_int64 expected, hex_of_int64 actual, actual = expected)
    | Chunk64 ->
        (* phase 38: the fetcher verified the covering
           segment chunk(s) in full before handing the
           row bytes here *)
        ("", "", true)
  in
  if not checksum_ok then
    raise
      (Corrupt
         (Printf.sprintf
            "index row checksum mismatch on table %s column              %d (row %d bytes, expected %s, actual %s)"
            t.name col len expected_hex actual_hex));
  let row =
    parse_cells_go ~compact data (pos + len) t.n_columns pos
  in
  if not (row_key_matches row col key) then
    raise (Corrupt "index key mismatch");
  row

let parse_snap_row ~compact t col key len checksum bytes =
  parse_snap_row_at ~compact t col key bytes 0 len checksum

let snap_fd_for db t =
  let path =
    match t.snap with
    | Some st -> Some st.st_path
    | None -> db.base_path
  in
  match path with
  | Some p -> base_fd db p
  | None -> raise (Corrupt "index row without base file")

(* Phase 38 packed-row fetch, phase 39 sub-chunks: locate
   the segment holding [offset], read and lane64-verify
   each chunk the row spans (2048-byte chunks on DUCKDB6,
   256-byte sub-chunks on DUCKDB7; verified chunks cached
   per db, cleared wholesale past the cap), and parse the
   row out of the verified bytes.  A row whose segment
   carries no chunk table is corruption, never a silent
   unverified read.  Raises [Corrupt] / [Unix_error]. *)
(* Phase 39: the cap is entry- and arena-bounded (8192
   sub-chunks = 2 MiB of payload, 4 MiB of arena chunks
   retained at most): phase 38's 512 entries cleared
   wholesale twice inside one 1000-key scattered chain,
   re-reading and re-verifying chunks it had just held. *)
let chunk_cache_cap = 8192
let chunk_arena_cap_chunks = 16 (* 16 x 256 KiB = 4 MiB *)

let packed_segment_of db t offset len =
  let contains seg =
    offset >= seg.seg_offset + 4
    && offset + len <= seg.seg_offset + 4 + seg.seg_len
  in
  match db.last_packed_seg with
  | Some seg when contains seg && seg.seg_chunks <> "" -> seg
  | _ ->
  let from_table =
    match t.snap with
    | None -> None
    | Some st ->
        if Array.length st.st_segments = 1 then
          let seg = st.st_segments.(0) in
          if contains seg then Some seg else None
        else Array.find_opt contains st.st_segments
  in
  (* phase 39: a live table (saving process, materialized)
     has no [snap]; the base file's packed segment
     registry resolves the chunk table by offset *)
  let from_registry () =
    let segs = db.packed_segments in
    let lo = ref 0 and hi = ref (Array.length segs) in
    while !lo < !hi do
      let mid = (!lo + !hi) / 2 in
      if segs.(mid).seg_offset + 4 <= offset then
        lo := mid + 1
      else hi := mid
    done;
    if !lo = 0 then None
    else
      let seg = segs.(!lo - 1) in
      if contains seg then Some seg else None
  in
  let seg =
    match
      match from_table with
      | Some seg -> Some seg
      | None -> from_registry ()
    with
    | Some seg ->
        if seg.seg_chunks = "" then
          raise (Corrupt "packed row without chunk table");
        seg
    | None -> raise (Corrupt "packed row outside segments")
  in
  db.last_packed_seg <- Some seg;
  seg

(* Phase 40: cache key / resident-view lookup shared by
   the single fetch and the batch path.  [None] key means
   the (segment, chunk) pair is outside the keyable shape
   and is never cached (read and verified uncached, never
   aliased onto another chunk's key). *)
let chunk_cache_key seg idx =
  if idx >= 1 lsl 24 || seg.seg_offset >= 1 lsl 38 then None
  else Some ((seg.seg_offset lsl 24) lor idx)

let cached_chunk db seg idx =
  match chunk_cache_key seg idx with
  | None -> None
  | Some k -> (
      match db.last_chunk with
      | Some (k', view) when k' = k -> Some view
      | _ -> Hashtbl.find_opt db.chunk_cache k)

let verified_chunk db fd seg idx =
  let cb = seg.seg_chunk_bytes in
  let start = idx * cb in
  let len = min cb (seg.seg_len - start) in
  if len < 1 || idx * 8 >= String.length seg.seg_chunks then
    raise (Corrupt "segment chunk out of range");
  (* int key: segment offset in the high bits, chunk index
     below 2^24 (a 4 GiB segment of sub-chunks); outside
     that shape the chunk is read and verified uncached,
     never aliased onto another chunk's key.  Verified
     chunks live in a bump arena (phase 31 lesson:
     per-chunk string allocation page faults cost more
     than the read); the cache holds views into it, reset
     wholesale with the arena past the cap. *)
  match chunk_cache_key seg idx with
  | None ->
      let data =
        read_exact_at fd (seg.seg_offset + 4 + start) len
      in
      if
        lane64_sub data 0 len
        <> String.get_int64_be seg.seg_chunks (idx * 8)
      then
        raise (Corrupt "segment chunk checksum mismatch");
      (data, 0, len)
  | Some cache_key -> begin
    match db.last_chunk with
    | Some (k, view) when k = cache_key -> view
    | _ -> (
        match Hashtbl.find_opt db.chunk_cache cache_key with
        | Some view ->
            db.last_chunk <- Some (cache_key, view);
            view
        | None ->
            if
              Hashtbl.length db.chunk_cache >= chunk_cache_cap
              || List.length db.chunk_arena
                 >= chunk_arena_cap_chunks
                 && db.chunk_arena_used + len
                    > (match db.chunk_arena with
                       | chunk :: _ -> Bytes.length chunk
                       | [] -> 0)
            then begin
              Hashtbl.clear db.chunk_cache;
              db.chunk_arena <- [];
              db.chunk_arena_used <- 0;
              db.last_chunk <- None
            end;
            let arena, off =
              match db.chunk_arena with
              | chunk :: _
                when db.chunk_arena_used + len
                     <= Bytes.length chunk ->
                  let off = db.chunk_arena_used in
                  db.chunk_arena_used <- off + len;
                  (chunk, off)
              | _ ->
                  let chunk =
                    Bytes.create (max (256 * 1024) len)
                  in
                  db.chunk_arena <- chunk :: db.chunk_arena;
                  db.chunk_arena_used <- len;
                  (chunk, 0)
            in
            read_exact_into_at_off fd
              (seg.seg_offset + 4 + start) arena off len;
            let data = Bytes.unsafe_to_string arena in
            if
              lane64_sub data off len
              <> String.get_int64_be seg.seg_chunks (idx * 8)
            then
              raise
                (Corrupt "segment chunk checksum mismatch");
            let view = (data, off, len) in
            Hashtbl.replace db.chunk_cache cache_key view;
            db.last_chunk <- Some (cache_key, view);
            view)
  end

let fetch_packed_row db fd t col key offset len =
  let seg = packed_segment_of db t offset len in
  let cb = seg.seg_chunk_bytes in
  let rel = offset - (seg.seg_offset + 4) in
  let first = rel / cb in
  let last = (rel + len - 1) / cb in
  let compact = db.base_format >= 5 in
  if first = last then begin
    let data, start, _len = verified_chunk db fd seg first in
    parse_snap_row_at ~compact t col key data
      (start + rel - (first * cb)) len Chunk64
  end
  else begin
    let buf = Bytes.create len in
    for idx = first to last do
      let data, start, chunk_len = verified_chunk db fd seg idx in
      let chunk_rel = idx * cb in
      let from = max rel chunk_rel in
      let upto = min (rel + len) (chunk_rel + chunk_len) in
      Bytes.blit_string data (start + from - chunk_rel) buf
        (from - rel) (upto - from)
    done;
    parse_snap_row_at ~compact t col key
      (Bytes.unsafe_to_string buf) 0 len Chunk64
  end

(* Phase 40: retain a span-verified sub-chunk in the
   verified-chunk cache (copy into the bump arena, same
   caps and wholesale reset as the single-fetch miss
   path).  Phase 39 streamed span chunks unretained, so
   a repeat batch -- or a later single fetch of a row
   the batch just verified -- re-read and re-verified
   bytes the process had already checked; retaining
   makes batch and single share one verified cache.
   Already-resident and unkeyable chunks are skipped. *)
let retain_verified_chunk db seg idx data off len =
  match chunk_cache_key seg idx with
  | None -> ()
  | Some cache_key ->
      if not (Hashtbl.mem db.chunk_cache cache_key) then begin
        if
          Hashtbl.length db.chunk_cache >= chunk_cache_cap
          || List.length db.chunk_arena
             >= chunk_arena_cap_chunks
             && db.chunk_arena_used + len
                > (match db.chunk_arena with
                   | chunk :: _ -> Bytes.length chunk
                   | [] -> 0)
        then begin
          Hashtbl.clear db.chunk_cache;
          db.chunk_arena <- [];
          db.chunk_arena_used <- 0;
          db.last_chunk <- None
        end;
        let arena, aoff =
          match db.chunk_arena with
          | chunk :: _
            when db.chunk_arena_used + len
                 <= Bytes.length chunk ->
              let aoff = db.chunk_arena_used in
              db.chunk_arena_used <- aoff + len;
              (chunk, aoff)
          | _ ->
              let chunk =
                Bytes.create (max (256 * 1024) len)
              in
              db.chunk_arena <- chunk :: db.chunk_arena;
              db.chunk_arena_used <- len;
              (chunk, 0)
        in
        Bytes.blit_string data off arena aoff len;
        Hashtbl.replace db.chunk_cache cache_key
          (Bytes.unsafe_to_string arena, aoff, len)
      end

(* Phase 39 batch packed fetch: [fetches] is offset-sorted
   (offset, len, key, slot).  Consecutive rows whose
   needed sub-chunk ranges are close (gap <= 8 KiB, span
   <= 1 MiB -- the phase-31 'U' row-span bounds) are read
   in one sequential span into the reused read buffer;
   each needed sub-chunk is lane64-verified in full from
   the span (a repeated sub-chunk once), gap sub-chunks
   are read but not verified, and rows parse in place.
   Phase 39 streamed span chunks unretained; phase 40
   retains each verified needed sub-chunk in the chunk
   cache (see [retain_verified_chunk]).
   A corrupt needed sub-chunk fails the whole batch,
   matching single-fetch semantics.  Raises [Corrupt] /
   [Unix_error].

   Phase 40: a row whose sub-chunks are all already
   resident in the verified-chunk cache (the common
   two-hop shape: the same rows were just fetched
   singly by another index) is parsed from the cache
   views through the single-fetch path instead of
   re-reading and re-verifying them inside a span --
   phase 39's span path ignored the cache, so the
   batch paid read+verify for bytes the process had
   already verified, which is why batch trailed the
   single-lookup chain that hits the cache.  Semantics
   match the single fetch exactly: resident bytes were
   verified in full when they entered the cache, and
   every non-resident needed sub-chunk still verifies
   in full from its span before use (a partially
   resident row takes the span path and verifies all
   of its sub-chunks from the fresh span bytes). *)
(* Phase 41: fetches arrive as parallel int arrays plus
   an offset-sorted index [order]; rows are handed to
   [store ki ei row].  The phase-40 form built a 5-tuple
   and a cons cell per fetch, an 8-tuple and a cons per
   cache miss, and a [Some] box per result slot -- pure
   plumbing allocation on top of the probe and parse,
   amplified by GC promotion while the batch result set
   is retained.  Misses now compact into the front of
   [order] in place. *)
(* Phase 41: packed-span extension at top level (a
   closure per span cost more than the ref cells it
   replaced).  Extend while the next miss is in the same
   segment, its needed sub-chunks start within the gap
   bound of the current span end, and the span stays
   within the size bound.  Returns (next index, span
   end). *)
let rec packed_span_extend seg cb chunk_lo offs lens order
    miss_count gap_bound len_bound j span_end =
  if j >= miss_count then (j, span_end)
  else begin
    let fi = order.(j) in
    let offset = offs.(fi) and len = lens.(fi) in
    if
      offset < seg.seg_offset + 4
      || offset + len > seg.seg_offset + 4 + seg.seg_len
    then (j, span_end)
    else begin
      let rel = offset - (seg.seg_offset + 4) in
      let lo = seg.seg_offset + 4 + ((rel / cb) * cb) in
      let last = (rel + len - 1) / cb in
      let hi =
        min (seg.seg_offset + 4 + seg.seg_len)
          (seg.seg_offset + 4 + ((last + 1) * cb))
      in
      if lo - span_end <= gap_bound && hi - chunk_lo <= len_bound
      then
        packed_span_extend seg cb chunk_lo offs lens order
          miss_count gap_bound len_bound (j + 1)
          (max span_end hi)
      else (j, span_end)
    end
  end

let fetch_packed_batch db fd t col keys_arr store offs lens
    kis eis order =
  let compact = db.base_format >= 5 in
  let n = Array.length order in
  (* one pass resolves each fetch; fully resident rows
     parse from the verified cache at once and only
     misses stay in [order] (offset order kept) for span
     coalescing.  Fetches are offset-sorted, so the
     segment changes rarely; the last resolved segment
     is threaded through the loop instead of re-walking
     the segment array per row. *)
  let rec pass k miss_count last_seg =
    if k >= n then miss_count
    else begin
      let fi = order.(k) in
      let offset = offs.(fi) and len = lens.(fi) in
      let seg =
        match last_seg with
        | Some seg
          when offset >= seg.seg_offset + 4
               && offset + len
                  <= seg.seg_offset + 4 + seg.seg_len
               && seg.seg_chunks <> "" ->
            seg
        | _ -> packed_segment_of db t offset len
      in
      let cb = seg.seg_chunk_bytes in
      let rel = offset - (seg.seg_offset + 4) in
      let first = rel / cb in
      let last = (rel + len - 1) / cb in
      let key = keys_arr.(kis.(fi)) in
      (* parse a fully resident row straight from the
         cache views found here -- re-entering the
         single-fetch path would resolve the segment and
         look every sub-chunk up a second time *)
      let resident =
        if first = last then
          match cached_chunk db seg first with
          | Some (data, start, _) ->
              store kis.(fi) eis.(fi)
                (parse_snap_row_at ~compact t col key data
                   (start + rel - (first * cb)) len Chunk64);
              true
          | None -> false
        else begin
          let rec collect idx acc =
            if idx > last then Some (List.rev acc)
            else
              match cached_chunk db seg idx with
              | Some view -> collect (idx + 1) (view :: acc)
              | None -> None
          in
          match collect first [] with
          | None -> false
          | Some views ->
              let buf = Bytes.create len in
              List.iteri
                (fun m (data, start, chunk_len) ->
                  let chunk_rel = (first + m) * cb in
                  let from = max rel chunk_rel in
                  let upto =
                    min (rel + len) (chunk_rel + chunk_len)
                  in
                  Bytes.blit_string data
                    (start + from - chunk_rel) buf
                    (from - rel) (upto - from))
                views;
              store kis.(fi) eis.(fi)
                (parse_snap_row_at ~compact t col key
                   (Bytes.unsafe_to_string buf) 0 len Chunk64);
              true
        end
      in
      if resident then pass (k + 1) miss_count (Some seg)
      else begin
        order.(miss_count) <- fi;
        pass (k + 1) (miss_count + 1) (Some seg)
      end
    end
  in
  let miss_count = pass 0 0 None in
  (* span phase over the compacted misses; segment and
     sub-chunk range are recomputed from offset/len (the
     segment memo makes this one array walk per span).
     Phase 51: span bounds adapt to cold reads (see
     [span_adapt]); warm plans are unchanged. *)
  let adapt = span_adapt_create () in
  let rec spans i last_seg =
    if i < miss_count then begin
      let fi0 = order.(i) in
      let offset0 = offs.(fi0) and len0 = lens.(fi0) in
      let seg =
        match last_seg with
        | Some seg
          when offset0 >= seg.seg_offset + 4
               && offset0 + len0
                  <= seg.seg_offset + 4 + seg.seg_len
               && seg.seg_chunks <> "" ->
            seg
        | _ -> packed_segment_of db t offset0 len0
      in
      let cb = seg.seg_chunk_bytes in
      let rel0 = offset0 - (seg.seg_offset + 4) in
      let first0 = rel0 / cb in
      let chunk_lo = seg.seg_offset + 4 + (first0 * cb) in
      let chunk_hi_of offset len =
        let last = (offset - (seg.seg_offset + 4) + len - 1) / cb in
        min (seg.seg_offset + 4 + seg.seg_len)
          (seg.seg_offset + 4 + ((last + 1) * cb))
      in
      let j, span_end =
        packed_span_extend seg cb chunk_lo offs lens order
          miss_count (span_gap_bound adapt)
          (span_len_bound adapt) (i + 1)
          (chunk_hi_of offset0 len0)
      in
      let span_len = span_end - chunk_lo in
      let buf =
        if span_len <= read_buf_max then
          ensure_read_buf db span_len
        else Bytes.create span_len
      in
      read_span_adapt adapt fd chunk_lo buf span_len;
      let data = Bytes.unsafe_to_string buf in
      let verified_upto = ref (-1) in
      for k = i to j - 1 do
        let fi = order.(k) in
        let offset = offs.(fi) and len = lens.(fi) in
        let rel = offset - (seg.seg_offset + 4) in
        let first = rel / cb in
        let last = (rel + len - 1) / cb in
        for idx = first to last do
          if idx > !verified_upto then begin
            let cstart = seg.seg_offset + 4 + (idx * cb) in
            let clen = min cb (seg.seg_len - (idx * cb)) in
            if
              clen < 1
              || idx * 8 >= String.length seg.seg_chunks
            then
              raise (Corrupt "segment chunk out of range");
            if
              lane64_sub data (cstart - chunk_lo) clen
              <> String.get_int64_be seg.seg_chunks (idx * 8)
            then
              raise
                (Corrupt "segment chunk checksum mismatch");
            retain_verified_chunk db seg idx data
              (cstart - chunk_lo) clen;
            verified_upto := idx
          end
        done;
        store kis.(fi) eis.(fi)
          (parse_snap_row_at ~compact t col
             keys_arr.(kis.(fi)) data (offset - chunk_lo) len
             Chunk64)
      done;
      spans j (Some seg)
    end
  in
  spans 0 None

(* Fetch the row behind one index entry, verifying snapshot
   rows against the index checksum and the key cell.
   Phase 31: the row is read into the reused read buffer
   and parsed in place (parsed text cells own copies, so
   nothing retained points into the buffer); oversized
   rows allocate fresh.  Raises [Corrupt] / [Unix_error];
   callers convert. *)
let entry_row_fd db fd t col key = function
  | Live_row row -> row
  | Overlay_row (_, row) -> row
  | Snap_row (offset, len, Chunk64) ->
      fetch_packed_row db fd t col key offset len
  | Snap_row (offset, len, checksum) ->
      let compact = db.base_format >= 5 in
      if len <= read_buf_max then begin
        let buf = ensure_read_buf db len in
        read_exact_into_at fd offset buf len;
        parse_snap_row_at ~compact t col key
          (Bytes.unsafe_to_string buf) 0 len checksum
      end
      else
        parse_snap_row ~compact t col key len checksum
          (read_exact_at fd offset len)

let entry_row db t col key entry =
  match entry with
  | Live_row _ | Overlay_row _ ->
      entry_row_fd db Unix.stdin t col key entry
  | Snap_row _ -> entry_row_fd db (snap_fd_for db t) t col key entry

(* Phase 41: forward-recursive entry->row map; the
   [List.map (entry_row db t col key)] form allocated a
   partial-application closure per lookup.
   Phase 48: a long single-key list (the cold first
   [list] after reopen) fetched every packed row
   through [fetch_packed_row] -- one lseek+read per
   256-byte sub-chunk, ~80k tiny reads for a
   10000x2KiB session, which on a cold page cache
   measured 29.5s against 0.05s warm, while the
   batch path ([lookup_many_by]) already coalesced
   the same rows into offset-sorted span reads.
   Lists with at least 8 snapshot rows now route
   them through the batch span fetches (packed rows
   via [fetch_packed_batch], plain snapshot rows
   span-coalesced with the same bounds; verification
   and cache retention identical to the batch path,
   resident rows parsed from cache); live/overlay
   rows keep the per-row fetch.  (Rows over the
   packed average bound carry their own checksum, so
   a 2KiB-row list is plain snapshot rows, one
   lseek+read per row before this phase.)
   Row order is the entry order (slots), every row
   still verifies before use, and a corrupt row
   fails the whole list exactly as before -- only
   which corrupt row is reported first can differ
   when several are corrupt, the same latitude
   [lookup_many_by] already has.  No format change. *)
let rec rows_of_entries_small db t col key = function
  | [] -> []
  | entry :: rest ->
      entry_row db t col key entry
      :: rows_of_entries_small db t col key rest

let rows_of_entries db t col key entries =
  let snap_count =
    List.fold_left
      (fun acc -> function Snap_row _ -> acc + 1 | _ -> acc)
      0 entries
  in
  if snap_count < 8 then rows_of_entries_small db t col key entries
  else begin
    let n = List.length entries in
    let slots = Array.make n None in
    (* packed rows and plain snapshot rows batch
       separately, exactly as [lookup_many_by] splits
       them; both fill slots by entry index *)
    let packed = ref [] and plain = ref [] in
    List.iteri
      (fun i -> function
        | Snap_row (offset, len, Chunk64) ->
            packed := (offset, len, i) :: !packed
        | Snap_row (offset, len, checksum) ->
            plain := (offset, len, checksum, i) :: !plain
        | entry -> slots.(i) <- Some (entry_row db t col key entry))
      entries;
    let fd = snap_fd_for db t in
    (match !packed with
     | [] -> ()
     | rows ->
         let m = List.length rows in
         let offs = Array.make m 0 and lens = Array.make m 0 in
         let kis = Array.make m 0 and eis = Array.make m 0 in
         List.iteri
           (fun j (offset, len, i) ->
             offs.(j) <- offset;
             lens.(j) <- len;
             eis.(j) <- i)
           rows;
         let order = Array.init m (fun i -> i) in
         Array.sort (fun a b -> compare offs.(a) offs.(b)) order;
         fetch_packed_batch db fd t col [| key |]
           (fun _ ei row -> slots.(ei) <- Some row)
           offs lens kis eis order);
    (match !plain with
     | [] -> ()
     | rows ->
         (* phase 48: span-coalesced plain snapshot fetch,
            same bounds as the batch path's
            [fetch_snap_batch] (gap <= 8 KiB, span <=
            1 MiB, first row of a span always taken);
            each row checksum-verifies in full from the
            span before use.  Phase 51: bounds adapt to
            cold reads (see [span_adapt]); warm plans
            are unchanged. *)
         let arr = Array.of_list rows in
         Array.sort
           (fun (a, _, _, _) (b, _, _, _) -> compare a b)
           arr;
         let compact = db.base_format >= 5 in
         let m = Array.length arr in
         let adapt = span_adapt_create () in
         let rec spans i =
           if i < m then begin
             let offset, len, _, _ = arr.(i) in
             let gap_bound = span_gap_bound adapt in
             let len_bound = span_len_bound adapt in
             let rec extend j span_end =
               if j >= m then (j, span_end)
               else
                 let o, l, _, _ = arr.(j) in
                 if o - span_end <= gap_bound
                    && o + l - offset <= len_bound
                 then extend (j + 1) (max span_end (o + l))
                 else (j, span_end)
             in
             let j, span_end = extend (i + 1) (offset + len) in
             let span_len = span_end - offset in
             let buf =
               if span_len <= read_buf_max then
                 ensure_read_buf db span_len
               else Bytes.create span_len
             in
             read_span_adapt adapt fd offset buf span_len;
             let span = Bytes.unsafe_to_string buf in
             for k = i to j - 1 do
               let o, l, checksum, ei = arr.(k) in
               slots.(ei) <-
                 Some
                   (parse_snap_row_at ~compact t col key span
                      (o - offset) l checksum)
             done;
             spans j
           end
         in
         spans 0);
    let rec build i acc =
      if i < 0 then acc
      else
        match slots.(i) with
        | Some row -> build (i - 1) (row :: acc)
        | None -> raise (Corrupt "list lookup slot unfilled")
    in
    build (n - 1) []
  end

(* Rows of [table] whose [column] equals [key], insertion
   order.  With a declared index this fetches exactly the
   matching rows (snapshot rows by file offset, verified
   against the index checksum and the key cell itself);
   without one it scans, materializing the table. *)
(* Phase 32 fused single-key probe+fetch on a clean
   sorted segment whose candidate range is a single
   block (the common case): one directory search, the
   block probed in its arena view, matched rows fetched
   through one resolved fd and parsed in place -- no
   intermediate entry-list plumbing through the general
   index-entries layers.  Returns [None] when the fast
   path does not apply (hash cache built, overlay,
   stale snapshot, 'X' segment, or a duplicate span
   crossing block boundaries); the caller then takes
   the general path with identical semantics.  A key
   below every block range answers [Some []] without
   touching a block, exactly as the general probe does.
   Raises [Corrupt] / [Unix_error]; caller converts. *)
let lookup_by_sorted_fast db t col ki key =
  match ki.ki_cache with
  | Some _ -> None
  | None -> (
      match (ki.ki_snap, db.base_path) with
      | Some (offset, len), Some path
        when (not t.snap_stale) && not (overlay_nonempty t) -> (
      match sorted_descriptor db ki path offset len with
      | None -> None
      | Some si ->
          let blocks = si.si_blocks in
          let first = candidate_first si key in
          if
            first >= Array.length blocks
            || compare_cell blocks.(first).blk_first key > 0
          then Some []
          else if
            first + 1 < Array.length blocks
            && compare_cell blocks.(first + 1).blk_first key <= 0
          then None (* duplicate span: general path *)
          else begin
            let view =
              block_view_for_probe db path offset si first
            in
            let entries =
              probe_block ~want_meta:false si blocks.(first) key
                view
            in
            match entries with
            | [] -> Some []
            | _ ->
                (* phase 48: same span-coalesced fetch as
                   the general list path *)
                Some
                  (rows_of_entries db t col key
                     (List.map fst entries))
          end)
      | _ -> None)

let lookup_by_classified db table column key =
  match find_table db table with
  | None -> Error (classified Other_error ("no such table: " ^ table))
  | Some t -> (
      match column_index t.columns column with
      | None ->
          Error
            (classified Other_error
               ("no such column: " ^ table ^ "." ^ column))
      | Some col -> (
          match find_index db table column with
          | None ->
              Result.map
                (List.filter (fun row ->
                     List.nth_opt row col = Some key))
                (select_all_classified db table)
          | Some ki -> (
              match
                with_query_classified (fun () ->
                    lookup_by_sorted_fast db t col ki key)
              with
              | Error _ as e -> e
              | Ok (Some rows) -> Ok rows
              | Ok None ->
                  Result.bind
                    (index_entries_for_key_classified db ki t col key)
                    (fun entries ->
                      with_query_classified (fun () ->
                          rows_of_entries db t col key entries)))))

let lookup_by db table column key =
  Result.map_error classified_error_to_string
    (lookup_by_classified db table column key)

(* ---- covering metadata + batch lookup (phase 29) ----

   [lookup_meta_by] is the metadata twin of [lookup_by]:
   same matching rows, insertion order, but answers
   [row_meta] (offset, serialized length, per-column
   Int value / Text length / Null) instead of row cells.
   On a clean 'Z' covering segment the answer comes from
   the checksum-verified index block alone -- row bytes
   are never read, so row-data corruption is not (and
   cannot be) reported by a metadata query; it surfaces
   on the first full-row fetch, exactly like an untouched
   index block.  On 'Y'/'X' segments, with an overlay, or
   on a live table, metadata is derived from the fetched
   row (same answer, row touched).  Without a declared
   index it scans, materializing, like [lookup_by].

   [lookup_many_by] is the batch full-row form: probe
   every key first, then read the matched snapshot rows
   in file-offset order (sequential prefetch instead of
   random reads in key order; duplicate offsets read
   once), verifying each row checksum as usual, and
   return one row list per key in key order.
   [lookup_many_meta_by] is its metadata twin.  A corrupt
   block/row anywhere in the batch fails the whole call,
   matching the single-key error semantics. *)

let meta_of_cell = function
  | Null -> Meta_null
  | Int i -> Meta_int i
  | Text s -> Meta_text_len (String.length s)

(* Serialized row length in the base file's row encoding
   (phase 37: compact on a DUCKDB5 base, fixed-width
   before; a fresh db has no snapshot rows, so the legacy
   length is only a reporting convention there). *)
let row_serialized_len db row =
  let size =
    if db.base_format >= 5 then cell_compact_size else cell_size
  in
  List.fold_left (fun acc cell -> acc + size cell) 0 row

(* [row_meta] for one entry; covering metadata ([Some]
   non-key cells) is spliced around the key column
   without touching the row, anything else derives from
   the row itself.  Raises [Corrupt] / [Unix_error]. *)
let row_meta_of_entry db t col key (entry, meta) =
  match (entry, meta) with
  | Snap_row (offset, len, _), Some non_key_meta ->
      if List.length non_key_meta <> List.length t.columns - 1
      then raise (Corrupt "index meta column count mismatch");
      let rest = ref non_key_meta in
      let cells =
        List.mapi
          (fun j _ ->
            if j = col then meta_of_cell key
            else begin
              let m = List.hd !rest in
              rest := List.tl !rest;
              m
            end)
          t.columns
      in
      { meta_offset = Some offset; meta_row_len = len;
        meta_cells = cells }
  | Snap_row (offset, len, _), None ->
      let row = entry_row db t col key entry in
      { meta_offset = Some offset; meta_row_len = len;
        meta_cells = List.map meta_of_cell row }
  | Overlay_row (offset, row), _ ->
      { meta_offset = Some offset;
        meta_row_len = row_serialized_len db row;
        meta_cells = List.map meta_of_cell row }
  | Live_row row, _ ->
      { meta_offset = None;
        meta_row_len = row_serialized_len db row;
        meta_cells = List.map meta_of_cell row }

let lookup_meta_entries_classified db t table col ki key =
  match ki with
  | None ->
      Result.map
        (fun rows ->
          List.filter_map
            (fun row ->
              if List.nth_opt row col = Some key then
                Some
                  { meta_offset = None;
                    meta_row_len = row_serialized_len db row;
                    meta_cells = List.map meta_of_cell row }
              else None)
            rows)
        (select_all_classified db table)
  | Some ki ->
      Result.bind
        (index_entries_meta_for_key_classified ~want_meta:true db ki t
           col key)
        (fun entries ->
          with_query_classified (fun () ->
              List.map (row_meta_of_entry db t col key) entries))

let lookup_meta_entries db t table col ki key =
  Result.map_error classified_error_to_string
    (lookup_meta_entries_classified db t table col ki key)

let lookup_meta_by_classified db table column key =
  match find_table db table with
  | None -> Error (classified Other_error ("no such table: " ^ table))
  | Some t -> (
      match column_index t.columns column with
      | None ->
          Error
            (classified Other_error
               ("no such column: " ^ table ^ "." ^ column))
      | Some col ->
          lookup_meta_entries_classified db t table col
            (find_index db table column) key)

let lookup_meta_by db table column key =
  Result.map_error classified_error_to_string
    (lookup_meta_by_classified db table column key)

(* Phase 41: forward-recursive entry->row/meta maps at
   top level; the [List.map (f db t col key)] forms
   allocated a partial-application closure per key. *)
let rec row_metas_of_entries db t col key = function
  | [] -> []
  | entry :: rest ->
      row_meta_of_entry db t col key entry
      :: row_metas_of_entries db t col key rest

(* Phase 41 in-place int-array quicksort (median-of-
   three pivot, insertion sort under 16 elements):
   [Array.sort] allocated an auxiliary array and called
   a comparator closure per comparison, on every batch
   hop.  Sorts [a.(0 .. count)) ascending. *)
let rec sort_int_range a lo hi =
  if hi - lo <= 16 then begin
    for i = lo + 1 to hi - 1 do
      let v = a.(i) in
      let j = ref (i - 1) in
      while !j >= lo && a.(!j) > v do
        a.(!j + 1) <- a.(!j);
        decr j
      done;
      a.(!j + 1) <- v
    done
  end
  else begin
    let mid = (lo + hi) / 2 in
    (* median of three into a.(hi-1) as pivot *)
    if a.(mid) < a.(lo) then begin
      let tmp = a.(lo) in
      a.(lo) <- a.(mid);
      a.(mid) <- tmp
    end;
    if a.(hi - 1) < a.(lo) then begin
      let tmp = a.(lo) in
      a.(lo) <- a.(hi - 1);
      a.(hi - 1) <- tmp
    end;
    if a.(hi - 1) < a.(mid) then begin
      let tmp = a.(mid) in
      a.(mid) <- a.(hi - 1);
      a.(hi - 1) <- tmp
    end;
    (* now a.(lo) <= a.(mid) <= a.(hi-1); pivot = a.(mid),
       park it at hi-2 (a.(lo) and a.(hi-1) are sentinels) *)
    let pivot = a.(mid) in
    a.(mid) <- a.(hi - 2);
    a.(hi - 2) <- pivot;
    let i = ref (lo + 1) in
    let j = ref (hi - 3) in
    let rec partition () =
      while a.(!i) < pivot do incr i done;
      while a.(!j) > pivot do decr j done;
      if !i <= !j then begin
        let tmp = a.(!i) in
        a.(!i) <- a.(!j);
        a.(!j) <- tmp;
        incr i;
        decr j;
        partition ()
      end
    in
    partition ();
    a.(hi - 2) <- a.(!i);
    a.(!i) <- pivot;
    sort_int_range a lo !i;
    sort_int_range a (!i + 1) hi
  end

(* Phase 41: offset order for a batch fetch array.
   Common shape packs (offset, index) into one int and
   sorts the int array directly -- no comparator closure
   calls, no tuple array; oversized batches/offsets fall
   back to sorting indices by offset.  Returns fetch
   indices in offset order (ties by fetch index). *)
let fetch_order offs count =
  let order = Array.make count 0 in
  if count < 1 lsl 20 then begin
    let overflow = ref false in
    for i = 0 to count - 1 do
      let off = offs.(i) in
      if off < 0 || off >= 1 lsl 42 then overflow := true;
      order.(i) <- (off lsl 20) lor i
    done;
    if !overflow then begin
      for i = 0 to count - 1 do order.(i) <- i done;
      Array.sort (fun a b -> compare offs.(a) offs.(b)) order
    end
    else begin
      sort_int_range order 0 count;
      for i = 0 to count - 1 do
        order.(i) <- order.(i) land ((1 lsl 20) - 1)
      done
    end
  end
  else begin
    for i = 0 to count - 1 do order.(i) <- i done;
    Array.sort (fun a b -> compare offs.(a) offs.(b)) order
  end;
  order

let lookup_many_meta_by_classified db table column keys =
  match find_table db table with
  | None -> Error (classified Other_error ("no such table: " ^ table))
  | Some t -> (
      match column_index t.columns column with
      | None ->
          Error
            (classified Other_error
               ("no such column: " ^ table ^ "." ^ column))
      | Some col ->
          let ki = find_index db table column in
          match ki with
          | Some ki -> (
              let keys_arr = Array.of_list keys in
              match
                batch_index_entries_classified ~want_meta:true db ki t
                  col keys_arr
              with
              | Some (Error _ as e) -> e
              | Some (Ok per_key) ->
                  with_query_classified (fun () ->
                      (* phase 41: direct loop, no [Array.map2]
                         or per-key partial-application closure *)
                      let out =
                        Array.make (Array.length per_key) []
                      in
                      for ki = 0 to Array.length per_key - 1 do
                        out.(ki) <-
                          row_metas_of_entries db t col
                            keys_arr.(ki) per_key.(ki)
                      done;
                      Array.to_list out)
              | None ->
                  let rec go acc = function
                    | [] -> Ok (List.rev acc)
                    | key :: rest -> (
                        match
                          lookup_meta_entries_classified db t table
                            col (Some ki) key
                        with
                        | Ok metas -> go (metas :: acc) rest
                        | Error _ as e -> e)
                  in
                  go [] keys)
          | None ->
              let rec go acc = function
                | [] -> Ok (List.rev acc)
                | key :: rest -> (
                    match
                      lookup_meta_entries_classified db t table col
                        None key
                    with
                    | Ok metas -> go (metas :: acc) rest
                    | Error _ as e -> e)
              in
              go [] keys)

let lookup_many_meta_by db table column keys =
  Result.map_error classified_error_to_string
    (lookup_many_meta_by_classified db table column keys)

(* Phase 41: span-coalesced snapshot-row fetch at top
   level (the closure form allocated an environment per
   span -- one per row when spans do not coalesce).
   [order] holds fetch indices in offset order; rows go
   to [store ki ei row].  Span bounds and verification
   are the phase-31/35 rules described at the call site. *)
let rec snap_span_extend s_offs s_lens order n_snap offset
    gap_bound len_bound j span_end =
  if j >= n_snap then (j, span_end)
  else begin
    let fi = order.(j) in
    let o = s_offs.(fi) in
    let l = s_lens.(fi) in
    if o - span_end <= gap_bound && o + l - offset <= len_bound
    then
      snap_span_extend s_offs s_lens order n_snap offset
        gap_bound len_bound (j + 1) (max span_end (o + l))
    else (j, span_end)
  end

(* Phase 51: [adapt] carries the cold-read span bounds
   for this batch (see [span_adapt]). *)
let rec fetch_snap_batch db fd t col keys_arr store s_offs
    s_lens s_kis s_eis s_checks order n_snap adapt i =
  if i < n_snap then begin
    let fi0 = order.(i) in
    let offset = s_offs.(fi0) in
    let j, span_end =
      snap_span_extend s_offs s_lens order n_snap offset
        (span_gap_bound adapt) (span_len_bound adapt)
        (i + 1) (offset + s_lens.(fi0))
    in
    let span_len = span_end - offset in
    let buf =
      if span_len <= read_buf_max then
        ensure_read_buf db span_len
      else Bytes.create span_len
    in
    read_span_adapt adapt fd offset buf span_len;
    let span = Bytes.unsafe_to_string buf in
    let compact = db.base_format >= 5 in
    for k = i to j - 1 do
      let fi = order.(k) in
      store s_kis.(fi) s_eis.(fi)
        (parse_snap_row_at ~compact t col
           keys_arr.(s_kis.(fi)) span (s_offs.(fi) - offset)
           s_lens.(fi) s_checks.(fi))
    done;
    fetch_snap_batch db fd t col keys_arr store s_offs s_lens
      s_kis s_eis s_checks order n_snap adapt j
  end

(* Phase 41 growable batch fetch arrays: the fused probe
   emits entries before the total count is known, so
   fetches accumulate in parallel arrays that double on
   demand (initial capacity is the key count, the common
   one-entry-per-key shape never grows).  [fb_checks] is
   empty for the packed buffer, whose rows verify by
   segment chunk. *)
type batch_fetch_buf = {
  mutable fb_offs : int array;
  mutable fb_lens : int array;
  mutable fb_kis : int array;
  mutable fb_eis : int array;
  mutable fb_checks : row_checksum array;
  mutable fb_len : int;
}

let batch_fetch_buf_create cap with_checks =
  { fb_offs = Array.make cap 0;
    fb_lens = Array.make cap 0;
    fb_kis = Array.make cap 0;
    fb_eis = Array.make cap 0;
    fb_checks =
      (if with_checks then Array.make cap Chunk64 else [||]);
    fb_len = 0 }

let batch_fetch_buf_push buf ki ei offset len checksum =
  if buf.fb_len = Array.length buf.fb_offs then begin
    let cap = max 16 (2 * Array.length buf.fb_offs) in
    let grow_int a =
      let b = Array.make cap 0 in
      Array.blit a 0 b 0 buf.fb_len;
      b
    in
    buf.fb_offs <- grow_int buf.fb_offs;
    buf.fb_lens <- grow_int buf.fb_lens;
    buf.fb_kis <- grow_int buf.fb_kis;
    buf.fb_eis <- grow_int buf.fb_eis;
    if Array.length buf.fb_checks > 0 then begin
      let b = Array.make cap Chunk64 in
      Array.blit buf.fb_checks 0 b 0 buf.fb_len;
      buf.fb_checks <- b
    end
  end;
  let i = buf.fb_len in
  buf.fb_offs.(i) <- offset;
  buf.fb_lens.(i) <- len;
  buf.fb_kis.(i) <- ki;
  buf.fb_eis.(i) <- ei;
  if Array.length buf.fb_checks > 0 then
    buf.fb_checks.(i) <- checksum;
  buf.fb_len <- i + 1

let lookup_many_by_classified db table column keys =
  match find_table db table with
  | None -> Error (classified Other_error ("no such table: " ^ table))
  | Some t -> (
      match column_index t.columns column with
      | None ->
          Error
            (classified Other_error
               ("no such column: " ^ table ^ "." ^ column))
      | Some col -> (
          match find_index db table column with
          | None ->
              Result.map
                (fun rows ->
                  List.map
                    (fun key ->
                      List.filter
                        (fun row ->
                          List.nth_opt row col = Some key)
                        rows)
                    keys)
                (select_all_classified db table)
          | Some ki -> (
              (* Phase 41 parallel-array batch pipeline.
                 The phase-40 form still built, per key, a
                 [List.map fst] cons, an inner result array,
                 a fetch tuple + cons, a [Some] slot box,
                 and final [Array.map] / [Array.to_list]
                 layers; with the whole batch result
                 retained, that plumbing allocation drives
                 minor collections and promotion on top of
                 the probe+parse the single chain pays.
                 Now, on a clean sorted segment, the probe
                 emits entries straight into growable fetch
                 arrays (no per-key entry lists at all);
                 off that path the general probe fills the
                 same arrays.  Single-entry keys (the
                 common shape) store straight into the
                 result array, multi-entry keys through
                 slot arrays allocated only when one
                 exists. *)
              let keys_arr = Array.of_list keys in
              let n_keys = Array.length keys_arr in
              let counts = Array.make n_keys 0 in
              let p_buf =
                batch_fetch_buf_create (max 16 n_keys) false
              in
              let s_buf =
                batch_fetch_buf_create (max 16 n_keys) true
              in
              (* result assembly shared by both probe paths:
                 [prepare] builds results/multi_slots/store
                 once [counts] is final, [finish] fetches
                 and assembles *)
              let prepare () =
                let any_multi = ref false in
                for ki = 0 to n_keys - 1 do
                  if counts.(ki) > 1 then any_multi := true
                done;
                let results = Array.make n_keys [] in
                let multi_slots =
                  if !any_multi then begin
                    let slots = Array.make n_keys [||] in
                    for ki = 0 to n_keys - 1 do
                      if counts.(ki) > 1 then
                        slots.(ki) <-
                          Array.make counts.(ki) None
                    done;
                    slots
                  end
                  else [||]
                in
                let store ki ei row =
                  if counts.(ki) = 1 then
                    results.(ki) <- [ row ]
                  else multi_slots.(ki).(ei) <- Some row
                in
                (results, multi_slots, !any_multi, store)
              in
              let finish results multi_slots any_multi store =
                (* phase 38 packed rows verify via segment
                   chunks; phase 39 fetches them in offset
                   order with sub-chunk ranges coalesced
                   into span reads (see
                   [fetch_packed_batch]) instead of one
                   lseek+read per chunk *)
                if p_buf.fb_len > 0 then begin
                  let order =
                    fetch_order p_buf.fb_offs p_buf.fb_len
                  in
                  let fd = snap_fd_for db t in
                  fetch_packed_batch db fd t col keys_arr store
                    p_buf.fb_offs p_buf.fb_lens p_buf.fb_kis
                    p_buf.fb_eis order
                end;
                (* Phase 31 span-coalesced fetch in offset
                   order: consecutive rows whose gap is
                   small (<= 8 KiB of intervening bytes,
                   span capped at 1 MiB) are read in one
                   sequential span and parsed in place,
                   instead of one lseek+read per row; a
                   repeated offset (duplicate key) is
                   parsed from the same span bytes and
                   key-checked per requesting slot.  Every
                   row is still checksum-verified in full
                   before use.  Phase 35: the first row of
                   a span is always taken, even when it
                   alone exceeds the span cap (a >1 MiB
                   section cell); coalescing only bounds
                   the *additional* rows. *)
                if s_buf.fb_len > 0 then begin
                  let order =
                    fetch_order s_buf.fb_offs s_buf.fb_len
                  in
                  let fd = snap_fd_for db t in
                  fetch_snap_batch db fd t col keys_arr store
                    s_buf.fb_offs s_buf.fb_lens s_buf.fb_kis
                    s_buf.fb_eis s_buf.fb_checks order
                    s_buf.fb_len (span_adapt_create ()) 0
                end;
                (* assemble multi-entry keys in entry order;
                   a missing slot is corruption, exactly as
                   the phase-40 slot check *)
                if any_multi then
                  for ki = 0 to n_keys - 1 do
                    if counts.(ki) > 1 then begin
                      let slots = multi_slots.(ki) in
                      let rec build ei acc =
                        if ei < 0 then acc
                        else
                          match slots.(ei) with
                          | Some row ->
                              build (ei - 1) (row :: acc)
                          | None ->
                              raise
                                (Corrupt
                                   "batch lookup slot unfilled")
                      in
                      results.(ki) <- build (counts.(ki) - 1) []
                    end
                  done;
                for ki = 0 to n_keys - 1 do
                  if counts.(ki) = 1 && results.(ki) = [] then
                    raise
                      (Corrupt "batch lookup slot unfilled")
                done;
                Ok (Array.to_list results)
              in
              let emit ki offset len checksum =
                let ei = counts.(ki) in
                counts.(ki) <- ei + 1;
                match checksum with
                | Chunk64 ->
                    batch_fetch_buf_push p_buf ki ei offset len
                      checksum
                | _ ->
                    batch_fetch_buf_push s_buf ki ei offset len
                      checksum
              in
              try
                match batch_probe_emit_classified db ki t keys_arr emit with
                | Some (Error _ as e) -> e
                | Some (Ok ()) ->
                    let results, multi_slots, any_multi, store =
                      prepare ()
                    in
                    finish results multi_slots any_multi store
                | None -> (
                    (* general path: per-key entry lists from
                       the grouped probe or per-key probes,
                       filled into the same fetch arrays;
                       live/overlay rows store directly *)
                    let per_key_result =
                      match
                        batch_index_entries_classified
                          ~want_meta:false db ki t col keys_arr
                      with
                      | Some (Ok per_key) -> Ok per_key
                      | Some (Error _ as e) -> e
                      | None ->
                          let rec probe acc = function
                            | [] ->
                                Ok
                                  (Array.of_list (List.rev acc))
                            | key :: rest -> (
                                match
                                  index_entries_meta_for_key_classified
                                    ~want_meta:false db ki t col
                                    key
                                with
                                | Ok entries ->
                                    probe (entries :: acc) rest
                                | Error _ as e -> e)
                          in
                          probe [] keys
                    in
                    match per_key_result with
                    | Error _ as e -> e
                    | Ok per_key ->
                        for ki = 0 to n_keys - 1 do
                          counts.(ki) <-
                            List.length per_key.(ki)
                        done;
                        let results, multi_slots, any_multi,
                            store =
                          prepare ()
                        in
                        let rec fill ki entries ei =
                          match entries with
                          | [] -> ()
                          | (entry, _) :: rest -> (
                              (match entry with
                               | Snap_row (offset, len, Chunk64) ->
                                   batch_fetch_buf_push p_buf ki
                                     ei offset len Chunk64
                               | Snap_row (offset, len, checksum)
                                 ->
                                   batch_fetch_buf_push s_buf ki
                                     ei offset len checksum
                               | Live_row row
                               | Overlay_row (_, row) ->
                                   store ki ei row);
                              fill ki rest (ei + 1))
                        in
                        for ki = 0 to n_keys - 1 do
                          fill ki per_key.(ki) 0
                        done;
                        finish results multi_slots any_multi
                          store)
              with
              | Classified_error e -> Error e
              | Corrupt msg ->
                  Error
                    (classified Corrupt_file
                       ("corrupt db file: " ^ msg))
              | Unix.Unix_error (e, _, _) ->
                  Error
                    (classified Io_error
                       ("load: " ^ Unix.error_message e)))))

let lookup_many_by db table column keys =
  Result.map_error classified_error_to_string
    (lookup_many_by_classified db table column keys)

(* ---- keyed cold update / delete (phase 27) ----

   [update_many_by_key db table key_column updates] applies
   [(key, f)] pairs: each key must match exactly one row
   through a declared index on [key_column] (declare one
   with [create_index]; without it this errors honestly
   rather than scanning).  The index cache is built once
   for the whole batch -- that, plus fetching the matched
   rows, is the only table-size-dependent cost; a still-
   lazy table is not materialized, the new rows land in
   the overlay.  Every key, row width, cell bound and FK
   rule is validated before anything is applied, so a
   rejected batch writes nothing.  Duplicate keys in one
   batch are rejected.  The batch journals as one 'B'
   frame (see [JKeyedBatch]): [save] appends it in a
   single write + fsync, and a torn append drops the whole
   batch on the next load, never half.  Read-your-writes:
   [lookup_by] sees overlay rows immediately (present
   index caches are maintained entry by entry, absent
   ones reconcile the overlay when built), [select_all]
   folds the overlay in when it materializes, and journal
   replay after a restart rebuilds the same overlay
   without materializing.  On an already-materialized
   table the batch is one pass over the rows.  FK parent-
   key changes keep phase-24 semantics (rejected while
   referenced; the child check uses a declared index when
   present, else materializes the child).  Returns the
   number of rows matched.  [delete_many_by_key] is the
   tombstone twin ('E' frame, FK cascade as in
   [delete_where]). *)

type keyed_identity = Keyed_offset of int | Keyed_live of cell list

type keyed_prepared = {
  kp_key : cell;
  kp_identity : keyed_identity;
  kp_old : cell list;
  kp_new : cell list option; (* None = delete *)
}

(* Phase 86: keyed write-path classified errors, same
   contract as phase 85 query paths: kind at the raise
   site, historical message verbatim, string forms are
   wrappers.  [Other_error] covers caller-shape refusals
   (no table/column/index, duplicate key, no row / many
   rows for a key, column-count mismatch, cell-bound and
   FK refusals); corrupt/io come from the lazy index/row
   reads underneath. *)
let keyed_prepare_classified db table key_column ~validate_fk entries =
  match find_table db table with
  | None -> Error (classified Other_error ("no such table: " ^ table))
  | Some t -> (
      match column_index t.columns key_column with
      | None ->
          Error
            (classified Other_error
               ("no such column: " ^ table ^ "." ^ key_column))
      | Some col -> (
          match find_index db table key_column with
          | None ->
              Error
                (classified Other_error
                   ("no declared index on " ^ table ^ "." ^ key_column
                    ^ " (create_index first; keyed update never scans)"))
          | Some ki ->
              let seen = Hashtbl.create (max 16 (List.length entries * 2)) in
              let duplicate =
                List.exists
                  (fun (key, _) ->
                    if Hashtbl.mem seen key then true
                    else begin
                      Hashtbl.add seen key ();
                      false
                    end)
                  entries
              in
              if duplicate then
                Error
                  (classified Other_error
                     ("duplicate key in keyed batch on " ^ table))
              else
                try
                  let prepared =
                    List.map
                      (fun (key, f) ->
                        let found =
                          match
                            index_entries_for_key_classified db ki t
                              col key
                          with
                          | Ok entries -> entries
                          | Error e -> raise (Classified_error e)
                        in
                            let entry =
                              match found with
                              | [ entry ] -> entry
                              | [] ->
                                  raise
                                    (Failure
                                       ("keyed update: no row in "
                                        ^ table ^ " for key"))
                              | _ ->
                                  raise
                                    (Failure
                                       ("keyed update: key matches "
                                        ^ string_of_int
                                            (List.length found)
                                        ^ " rows in " ^ table
                                        ^ " (key column is not unique)"))
                            in
                            let old = entry_row db t col key entry in
                            let identity =
                              match entry with
                              | Snap_row (offset, _, _) ->
                                  Keyed_offset offset
                              | Overlay_row (offset, _) ->
                                  Keyed_offset offset
                              | Live_row row -> Keyed_live row
                            in
                            let new_row =
                              match f with
                              | None -> None
                              | Some f -> Some (f old)
                            in
                            (match new_row with
                             | Some row
                               when List.length row
                                    <> List.length t.columns ->
                                 raise
                                   (Failure
                                      "keyed update: column count \
                                       mismatch")
                             | _ -> ());
                            { kp_key = key; kp_identity = identity;
                              kp_old = old; kp_new = new_row })
                          entries
                      in
                      let rec validate = function
                        | [] -> Ok prepared
                        | kp :: rest -> (
                            let checks =
                              match kp.kp_new with
                              | None -> Ok ()
                              | Some row ->
                                  Result.bind (check_cells row)
                                    (fun () ->
                                      if not validate_fk then Ok ()
                                      else
                                        Result.bind
                                          (fk_check_row db table
                                             t.columns ~old:kp.kp_old
                                             row)
                                          (fun () ->
                                            fk_check_parent_key db
                                              table t.columns kp.kp_old
                                              row))
                            in
                            match checks with
                            | Ok () -> validate rest
                            | Error msg ->
                                Error (classified Other_error msg))
                      in
                      validate prepared
                    with
                    | Classified_error e -> Error e
                    | Failure msg ->
                        Error (classified Other_error msg)
                    | Corrupt msg ->
                        Error
                          (classified Corrupt_file
                             ("corrupt db file: " ^ msg))
                    | Unix.Unix_error (e, _, _) ->
                        Error
                          (classified Io_error
                             ("load: " ^ Unix.error_message e))))

let keyed_prepare db table key_column ~validate_fk entries =
  Result.map_error classified_error_to_string
    (keyed_prepare_classified db table key_column ~validate_fk entries)

(* Maintain every present index cache of [t] for prepared
   changes: drop the entry carrying each identity under its
   old key, re-add under the new key (updates only). *)
let keyed_maintain_caches db t prepared =
  List.iter
    (fun ki ->
      if ki.ki_table = t.name then
        match
          (ki.ki_cache, column_index t.columns ki.ki_column)
        with
        | Some cache, Some icol ->
            List.iter
              (fun kp ->
                match List.nth_opt kp.kp_old icol with
                | None -> ()
                | Some old_key ->
                    let matches entry =
                      match (kp.kp_identity, entry) with
                      | Keyed_offset offset, Snap_row (o, _, _) ->
                          o = offset
                      | Keyed_offset offset, Overlay_row (o, _) ->
                          o = offset
                      | Keyed_live row, Live_row r -> r = row
                      | _ -> false
                    in
                    let existing = Hashtbl.find_all cache old_key in
                    if List.exists matches existing then begin
                      List.iter
                        (fun _ -> Hashtbl.remove cache old_key)
                        existing;
                      List.iter
                        (fun entry ->
                          if not (matches entry) then
                            Hashtbl.add cache old_key entry)
                        (List.rev existing)
                    end;
                    (match kp.kp_new with
                     | None -> ()
                     | Some row -> (
                         match List.nth_opt row icol with
                         | Some new_key ->
                             let entry =
                               match kp.kp_identity with
                               | Keyed_offset offset ->
                                   Overlay_row (offset, row)
                               | Keyed_live _ -> Live_row row
                             in
                             Hashtbl.add cache new_key entry
                         | None -> ())))
              prepared
        | _ -> ())
    db.indexes

let keyed_apply db t col prepared =
  (match t.snap with
   | Some _ ->
       List.iter
         (fun kp ->
           match kp.kp_identity with
           | Keyed_offset offset ->
               Hashtbl.replace t.ov_replaced offset kp.kp_new
           | Keyed_live old ->
               let rec go = function
                 | [] -> []
                 | row :: rest when row = old -> (
                     match kp.kp_new with
                     | Some new_row -> new_row :: rest
                     | None -> rest)
                 | row :: rest -> row :: go rest
               in
               t.ov_inserted <- go t.ov_inserted)
         prepared
   | None ->
       t.snap_stale <- true;
       if prepared <> [] then t.base_layout <- None;
       let by_key = Hashtbl.create (max 16 (List.length prepared * 2)) in
       List.iter
         (fun kp -> Hashtbl.replace by_key kp.kp_key kp.kp_new)
         prepared;
       t.rows <-
         List.filter_map
           (fun row ->
             match List.nth_opt row col with
             | Some key -> (
                 match Hashtbl.find_opt by_key key with
                 | Some replacement -> replacement
                 | None -> Some row)
             | None -> Some row)
           t.rows);
  let deleted =
    List.length
      (List.filter (fun kp -> kp.kp_new = None) prepared)
  in
  t.row_count <- t.row_count - deleted;
  (* phase 47: maintain a built session_message index
     through keyed updates/deletes instead of dropping
     it (every save_session write used to force the next
     foreign-id probe to rebuild it by scanning every
     message row).  Shapes the maintenance cannot prove
     (malformed rows, id/session moves, deleting or
     lowering the session max seq, duplicate-id rows)
     still drop it, exactly as before. *)
  (if t.name = "session_message" && prepared <> [] then
     match db.sm_index with
     | None -> ()
     | Some (by_id, max_seq) ->
         let stale = ref false in
         List.iter
           (fun kp ->
             match session_message_row_of_cells kp.kp_old with
             | None -> stale := true
             | Some old -> (
                 match kp.kp_new with
                 | None ->
                     if
                       Hashtbl.find_opt by_id old.sm_id
                       = Some kp.kp_old
                     then Hashtbl.remove by_id old.sm_id
                     else stale := true;
                     if
                       Hashtbl.find_opt max_seq old.sm_session_id
                       = Some old.sm_seq
                     then stale := true
                 | Some new_cells -> (
                     match
                       session_message_row_of_cells new_cells
                     with
                     | None -> stale := true
                     | Some nw ->
                         if
                           nw.sm_id <> old.sm_id
                           || nw.sm_session_id
                              <> old.sm_session_id
                         then stale := true
                         else begin
                           Hashtbl.replace by_id nw.sm_id
                             new_cells;
                           if
                             nw.sm_seq < old.sm_seq
                             && Hashtbl.find_opt max_seq
                                  old.sm_session_id
                                = Some old.sm_seq
                           then stale := true
                           else if
                             nw.sm_seq
                             > Option.value
                                 (Hashtbl.find_opt max_seq
                                    nw.sm_session_id)
                                 ~default:(-1)
                           then
                             Hashtbl.replace max_seq
                               nw.sm_session_id nw.sm_seq
                         end)))
           prepared;
         if !stale then db.sm_index <- None);
  keyed_maintain_caches db t prepared

(* Shared core: [entries] is (key, Some f) for updates,
   (key, None) for deletes.  [journal_it] is false on
   replay (no journal, no change feed, no FK re-check: the
   frame was validated when written). *)
let keyed_batch_classified db table key_column ~journal_it entries =
  match find_table db table with
  | None -> Error (classified Other_error ("no such table: " ^ table))
  | Some t -> (
      match column_index t.columns key_column with
      | None ->
          Error
            (classified Other_error
               ("no such column: " ^ table ^ "." ^ key_column))
      | Some col ->
          Result.bind
            (keyed_prepare_classified db table key_column
               ~validate_fk:journal_it entries)
            (fun prepared ->
              let changed =
                List.filter
                  (fun kp -> kp.kp_new <> Some kp.kp_old)
                  prepared
              in
              keyed_apply db t col changed;
              if journal_it && changed <> [] then begin
                List.iter
                  (fun kp ->
                    record_change db table (Some kp.kp_old) kp.kp_new)
                  changed;
                let is_delete =
                  List.for_all (fun kp -> kp.kp_new = None) changed
                in
                if is_delete then
                  journal db
                    (JKeyedDeleteBatch
                       (table, key_column,
                        List.map (fun kp -> kp.kp_key) changed))
                    (List.fold_left
                       (fun acc kp ->
                         acc + cells_bytes [ kp.kp_key ] + 32)
                       64 changed)
                else
                  journal db
                    (JKeyedBatch
                       ( table, key_column,
                         List.map
                           (fun kp ->
                             ( kp.kp_key,
                               Option.get kp.kp_new ))
                           changed ))
                    (List.fold_left
                       (fun acc kp ->
                         acc + cells_bytes [ kp.kp_key ]
                         + cells_bytes (Option.get kp.kp_new)
                         + 32)
                       64 changed)
              end;
              (* FK cascade for keyed deletes, as delete_where *)
              let removed =
                List.filter_map
                  (fun kp ->
                    if kp.kp_new = None then Some kp.kp_old else None)
                  changed
              in
              if journal_it && removed <> [] then
                match fk_cascade db table t.columns removed with
                | Ok () -> Ok (List.length prepared)
                | Error msg -> Error (classified Other_error msg)
              else Ok (List.length prepared)))

let keyed_batch db table key_column ~journal_it entries =
  Result.map_error classified_error_to_string
    (keyed_batch_classified db table key_column ~journal_it entries)

let update_many_by_key_classified db table key_column updates =
  keyed_batch_classified db table key_column ~journal_it:true
    (List.map (fun (key, f) -> (key, Some f)) updates)

let update_many_by_key db table key_column updates =
  Result.map_error classified_error_to_string
    (update_many_by_key_classified db table key_column updates)

let update_by_key_classified db table key_column key f =
  update_many_by_key_classified db table key_column [ (key, f) ]

let update_by_key db table key_column key f =
  Result.map_error classified_error_to_string
    (update_by_key_classified db table key_column key f)

let delete_many_by_key_classified db table key_column keys =
  keyed_batch_classified db table key_column ~journal_it:true
    (List.map (fun key -> (key, None)) keys)

let delete_many_by_key db table key_column keys =
  Result.map_error classified_error_to_string
    (delete_many_by_key_classified db table key_column keys)

let delete_by_key_classified db table key_column key =
  delete_many_by_key_classified db table key_column [ key ]

let delete_by_key db table key_column key =
  Result.map_error classified_error_to_string
    (delete_by_key_classified db table key_column key)


(* ---- change detection: hash-compare sync (phase 35) ----

   Incremental-compile write-back: the caller supplies
   candidate rows (a full desired set for [sync_rows], a
   subset for [upsert_changed_rows]); each candidate's
   lane64 row hash is compared with the existing row's
   hash, and only added / modified / deleted rows are
   written (one keyed batch frame for updates, one for
   deletes, one insert frame per added row), so an
   unchanged row costs no journal bytes and no row fetch.
   On a cold table with a current 'W'/'V' covering index
   the existing hashes come from the index entries'
   row checksums (the same lane64 over the same row
   bytes) by scanning index blocks -- row bytes are never
   read for unchanged rows, and the table is not
   materialized; the overlay merges in exactly as in
   lookup.  Older segments whose entry checksum is not
   lane64 ('Z' FNV, 'Y'/'X' MD5 prefix) fall back to
   fetching each existing row to hash it (correct, just
   not fetch-free), as does a live table (rows in memory)
   or a built hash cache.  The key column must carry a
   declared index and be unique on both sides; duplicate
   keys error before anything is written.  Hash equality
   is treated as row equality: lane64 is a corruption
   check, not a MAC, so this is sound for accidental
   divergence (2^-64) and not against an adversary who
   can craft colliding rows.  The three apply steps are
   individually journal-atomic but not one transaction:
   a failure part-way (e.g. an FK rejection on an added
   row after deletes applied) leaves earlier steps
   applied and returns [Error]; candidate shape, bounds
   and duplicates are all validated before any write. *)

type keyed_change_set = {
  added_keys : cell list; (* candidate order *)
  modified_keys : cell list; (* candidate order *)
  deleted_keys : cell list; (* sorted by key *)
  unchanged_count : int;
}

(* Lane64 over the serialized row bytes -- the same value
   a 'U'/'V'/'W' index entry stores as its row checksum.
   Phase 37: the serialization follows the base file's
   row encoding (compact on DUCKDB5), so candidate hashes
   compare equal to entry checksums on either format. *)
(* Phase 42 streaming lane64: same value as [lane64_sub]
   over the concatenated bytes, fed in pieces so a row
   hash never materializes the row serialization (the
   sync unchanged path hashed every candidate through a
   growing [Buffer] plus a [Buffer.contents] copy).
   Full 32-byte groups feed the four lanes exactly as
   [lane64_sub]; the <32-byte tail is buffered and fed
   to lane 0 at finalize, as there. *)
type lane_hasher = {
  mutable lh_h0 : int64;
  mutable lh_h1 : int64;
  mutable lh_h2 : int64;
  mutable lh_h3 : int64;
  lh_tail : Bytes.t;
  mutable lh_fill : int;
  mutable lh_len : int;
  (* reusable serialization scratch for small rows *)
  lh_scratch : Bytes.t ref;
}

let lane_hasher_create () =
  { lh_h0 = 0xcbf29ce484222325L; lh_h1 = 0x9e3779b97f4a7c15L;
    lh_h2 = 0xc2b2ae3d27d4eb4fL; lh_h3 = 0x165667b19e3779f9L;
    lh_tail = Bytes.create 32; lh_fill = 0; lh_len = 0;
    lh_scratch = ref (Bytes.create 1024) }

let lane_feed_group h s pos =
  let prime = 0x100000001b3L in
  h.lh_h0 <-
    Int64.mul (Int64.logxor h.lh_h0 (String.get_int64_le s pos)) prime;
  h.lh_h1 <-
    Int64.mul
      (Int64.logxor h.lh_h1 (String.get_int64_le s (pos + 8)))
      prime;
  h.lh_h2 <-
    Int64.mul
      (Int64.logxor h.lh_h2 (String.get_int64_le s (pos + 16)))
      prime;
  h.lh_h3 <-
    Int64.mul
      (Int64.logxor h.lh_h3 (String.get_int64_le s (pos + 24)))
      prime

let lane_feed h s pos len =
  h.lh_len <- h.lh_len + len;
  let prime = 0x100000001b3L in
  let h0 = ref h.lh_h0 and h1 = ref h.lh_h1 in
  let h2 = ref h.lh_h2 and h3 = ref h.lh_h3 in
  let pos = ref pos and len = ref len in
  if h.lh_fill > 0 && !len > 0 then begin
    let take = min (32 - h.lh_fill) !len in
    Bytes.blit_string s !pos h.lh_tail h.lh_fill take;
    h.lh_fill <- h.lh_fill + take;
    pos := !pos + take;
    len := !len - take;
    if h.lh_fill = 32 then begin
      let tail = Bytes.unsafe_to_string h.lh_tail in
      h0 := Int64.mul (Int64.logxor !h0 (String.get_int64_le tail 0)) prime;
      h1 := Int64.mul (Int64.logxor !h1 (String.get_int64_le tail 8)) prime;
      h2 := Int64.mul (Int64.logxor !h2 (String.get_int64_le tail 16)) prime;
      h3 := Int64.mul (Int64.logxor !h3 (String.get_int64_le tail 24)) prime;
      h.lh_fill <- 0
    end
  end;
  while !len >= 32 do
    let j = !pos in
    h0 := Int64.mul (Int64.logxor !h0 (String.get_int64_le s j)) prime;
    h1 :=
      Int64.mul (Int64.logxor !h1 (String.get_int64_le s (j + 8))) prime;
    h2 :=
      Int64.mul (Int64.logxor !h2 (String.get_int64_le s (j + 16))) prime;
    h3 :=
      Int64.mul (Int64.logxor !h3 (String.get_int64_le s (j + 24))) prime;
    pos := j + 32;
    len := !len - 32
  done;
  if !len > 0 then begin
    Bytes.blit_string s !pos h.lh_tail 0 !len;
    h.lh_fill <- !len
  end;
  h.lh_h0 <- !h0;
  h.lh_h1 <- !h1;
  h.lh_h2 <- !h2;
  h.lh_h3 <- !h3

let lane_feed_byte h b =
  h.lh_len <- h.lh_len + 1;
  Bytes.set h.lh_tail h.lh_fill (Char.chr b);
  h.lh_fill <- h.lh_fill + 1;
  if h.lh_fill = 32 then begin
    lane_feed_group h (Bytes.unsafe_to_string h.lh_tail) 0;
    h.lh_fill <- 0
  end

let lane_hasher_final h =
  let prime = 0x100000001b3L in
  let tail = Bytes.unsafe_to_string h.lh_tail in
  let i = ref 0 in
  while !i + 8 <= h.lh_fill do
    h.lh_h0 <-
      Int64.mul
        (Int64.logxor h.lh_h0 (String.get_int64_le tail !i))
        prime;
    i := !i + 8
  done;
  while !i < h.lh_fill do
    h.lh_h0 <-
      Int64.mul
        (Int64.logxor h.lh_h0 (Int64.of_int (Char.code tail.[!i])))
        prime;
    incr i
  done;
  let v = Int64.mul (Int64.logxor h.lh_h0 h.lh_h1) prime in
  let v = Int64.mul (Int64.logxor v h.lh_h2) prime in
  let v = Int64.mul (Int64.logxor v h.lh_h3) prime in
  Int64.logxor v (Int64.of_int h.lh_len)

let lane_hasher_reset h =
  h.lh_h0 <- 0xcbf29ce484222325L;
  h.lh_h1 <- 0x9e3779b97f4a7c15L;
  h.lh_h2 <- 0xc2b2ae3d27d4eb4fL;
  h.lh_h3 <- 0x165667b19e3779f9L;
  h.lh_fill <- 0;
  h.lh_len <- 0

(* Serialize [row] into the hasher scratch when small;
   [Some size] or [None] for a large row (stream instead
   of copying a multi-MB cell). *)
let serialize_row_scratch h db row =
  let compact = db.base_format >= 5 in
  let size =
    List.fold_left
      (fun acc c ->
        acc + if compact then cell_compact_size c else cell_size c)
      0 row
  in
  if size > 8192 then None
  else begin
    if Bytes.length !(h.lh_scratch) < size then
      h.lh_scratch := Bytes.create (max 1024 (2 * size));
    let buf = !(h.lh_scratch) in
    let pos = ref 0 in
    List.iter
      (fun c ->
        pos :=
          if compact then write_cell_compact_bytes buf !pos c
          else write_cell_bytes buf !pos c)
      row;
    Some size
  end

let row_hash_for_with h db row =
  match serialize_row_scratch h db row with
  | Some size -> lane64_sub_bytes !(h.lh_scratch) 0 size
  | None -> begin
  lane_hasher_reset h;
  if db.base_format >= 5 then
    List.iter
      (function
        | Null -> lane_feed_byte h 0
        | Int i ->
            let n = int_byte_count i in
            lane_feed_byte h n;
            for k = n - 1 downto 0 do
              lane_feed_byte h
                (Int64.to_int
                   (Int64.logand (Int64.shift_right i (8 * k)) 0xffL))
            done
        | Text s ->
            let n = String.length s in
            if n <= 239 then lane_feed_byte h (16 + n)
            else begin
              lane_feed_byte h 9;
              let v = ref n in
              while !v >= 128 do
                lane_feed_byte h ((!v land 0x7f) lor 0x80);
                v := !v lsr 7
              done;
              lane_feed_byte h !v
            end;
            lane_feed h s 0 n)
      row
  else
    List.iter
      (function
        | Null -> lane_feed_byte h 0
        | Int i ->
            lane_feed_byte h 1;
            for k = 7 downto 0 do
              lane_feed_byte h
                (Int64.to_int
                   (Int64.logand (Int64.shift_right i (8 * k)) 0xffL))
            done
        | Text s ->
            lane_feed_byte h 2;
            let n = String.length s in
            for k = 3 downto 0 do
              lane_feed_byte h ((n lsr (8 * k)) land 0xff)
            done;
            lane_feed h s 0 n)
      row;
  lane_hasher_final h
  end

let row_hash_for db row = row_hash_for_with (lane_hasher_create ()) db row

(* Public row hash over the legacy fixed-width
   serialization (phase 35 API, unchanged): equal rows
   hash equal on every build.  Change detection compares
   against index-entry checksums and therefore uses
   [row_hash_for], which follows the base file encoding. *)
let row_hash row =
  let buf = Buffer.create 256 in
  put_row buf row;
  let bytes = Buffer.contents buf in
  lane64_sub bytes 0 (String.length bytes)

(* Decode every entry of one verified index block
   (change-detection scan twin of [probe_block]). *)
(* Phase 42: iterate entries in block order without
   building the entry list (sync merge-join consumes them
   streaming).  Covering metadata is not walked: the
   entry-offset table bounds each entry, and the block
   checksum already verified every byte; metadata shape
   is validated by the paths that read metadata. *)
let decode_block_entries_iter si blk view f =
  let bytes = view.bv_data in
  let base = view.bv_start in
  let limit = base + view.bv_len in
  if view.bv_len < 4 then raise (Corrupt "index block truncated");
  let count = u32_of_string bytes base in
  let table_entry =
    if si.si_packed then 1 else if si.si_slim then 2 else 4
  in
  if count < 1 || 4 + (table_entry * count) > view.bv_len then
    raise (Corrupt "index block entry count out of range");
  ignore blk;
  let packed_offsets =
    if si.si_packed then begin
      let offsets = Array.make count 0 in
      let pos = ref (4 + count) in
      for i = 0 to count - 1 do
        let len = Char.code bytes.[base + 4 + i] in
        if len < 1 then
          raise (Corrupt "packed entry length out of range");
        offsets.(i) <- !pos;
        pos := !pos + len
      done;
      if !pos > view.bv_len then
        raise (Corrupt "packed block length mismatch");
      offsets
    end
    else [||]
  in
  let prev_offset = ref 0 in
  let rel_of i =
    if si.si_packed then packed_offsets.(i)
    else if si.si_slim then
      (Char.code bytes.[base + 4 + (2 * i)] lsl 8)
      lor Char.code bytes.[base + 5 + (2 * i)]
    else u32_of_string bytes (base + 4 + (4 * i))
  in
  for i = 0 to count - 1 do
      let rel = rel_of i in
      let entry_end =
        base + if i + 1 < count then rel_of (i + 1) else view.bv_len
      in
      let pos = base + rel in
      if pos < base || pos >= limit then
        raise (Corrupt "index entry out of range");
      let cur = { data = bytes; pos } in
      let key =
        if si.si_packed && Char.code bytes.[pos] = 10 then begin
          cur.pos <- pos + 1;
          match blk.blk_first with
          | Int base_key ->
              Int (Int64.add base_key (get_zigzag cur))
          | _ ->
              raise (Corrupt "packed key delta without base")
        end
        else if si.si_compact then get_cell_compact cur
        else get_cell cur
      in
      let p = cur.pos in
      let row_offset, row_len, checksum, seq, p =
        if si.si_packed then begin
          let row_offset, p =
            if i mod 16 = 0 then uvarint_at bytes p limit
            else begin
              let d, p = zigzag_at bytes p limit in
              (!prev_offset + d, p)
            end
          in
          if row_offset < 0 then
            raise (Corrupt "index row offset out of range");
          prev_offset := row_offset;
          let row_len, p = uvarint_at bytes p limit in
          (row_offset, row_len, Chunk64, 0, p)
        end
        else if si.si_compact then begin
          let row_offset, p =
            if i mod 16 = 0 then uvarint_at bytes p limit
            else begin
              let d, p = zigzag_at bytes p limit in
              (!prev_offset + d, p)
            end
          in
          if row_offset < 0 then
            raise (Corrupt "index row offset out of range");
          prev_offset := row_offset;
          let row_len, p = uvarint_at bytes p limit in
          if p + 8 > limit then raise (Corrupt "truncated");
          let checksum = Lane64 (String.get_int64_be bytes p) in
          (row_offset, row_len, checksum, 0, p + 8)
        end
        else if si.si_slim then begin
          if p + 4 > limit then raise (Corrupt "truncated");
          let row_offset = u32_of_string bytes p in
          let row_len, p = uvarint_at bytes (p + 4) limit in
          if p + 8 > limit then raise (Corrupt "truncated");
          let checksum = Lane64 (String.get_int64_be bytes p) in
          (row_offset, row_len, checksum, 0, p + 8)
        end
        else begin
          if p + 16 > limit then raise (Corrupt "truncated");
          let hi32 = u32_of_string bytes p in
          if hi32 > 0x1fffff then raise (Corrupt "offset overflow");
          let row_offset = (hi32 lsl 32) lor u32_of_string bytes (p + 4) in
          let row_len = u32_of_string bytes (p + 8) in
          let checksum, p =
            if si.si_covering then begin
              if p + 20 > limit then raise (Corrupt "truncated");
              let c = String.get_int64_be bytes (p + 12) in
              ((if si.si_lane then Lane64 c else Fnv64 c), p + 20)
            end
            else (Md5_prefix (String.sub bytes (p + 12) 4), p + 16)
          in
          if p + 4 > limit then raise (Corrupt "truncated");
          let seq = u32_of_string bytes p in
          (row_offset, row_len, checksum, seq, p + 4)
        end
      in
      if row_len < 1 || row_len > max_record_bytes then
        raise (Corrupt "index row length out of range");
      if (not si.si_slim) && (not si.si_packed) && seq >= si.si_n
      then raise (Corrupt "index entry seq out of range");
      if p > entry_end || entry_end > limit then
        raise (Corrupt "index entry out of range");
      f key (Snap_row (row_offset, row_len, checksum))
  done

let decode_block_all_entries si blk view =
  let acc = ref [] in
  decode_block_entries_iter si blk view (fun key entry ->
      acc := (key, entry) :: !acc);
  List.rev !acc

(* Phase 42: hash a packed row in place.  The row bytes
   in the segment are exactly the compact serialization
   [row_hash_for] hashes, so after the sub-chunk(s) verify
   in full (same rule as a fetch) the hash is lane64 over
   those bytes -- no row parse, no cell allocation.  The
   phase-38 form fetched and parsed every packed row for
   change detection, which dominated sync on packed
   tables.  A row spanning sub-chunks feeds the verified
   pieces through the streaming hasher. *)
type packed_hash_state = {
  mutable ph_seg : snap_segment option;
  mutable ph_idx : int;
  mutable ph_data : string;
  mutable ph_start : int;
  (* absolute file range of the cached chunk view:
     [ph_data] at [ph_start] describes file bytes
     [ph_lo, ph_hi) *)
  mutable ph_lo : int;
  mutable ph_hi : int;
  (* phase 42 bulk segment buffer for streamed sync:
     the whole segment payload read once and every
     sub-chunk verified, instead of one lseek+read per
     256-byte chunk on a cold sync *)
  mutable ph_bulk : bool;
  mutable ph_seg_data : string;
  mutable ph_seg_lo : int;
  mutable ph_seg_hi : int;
}

let packed_hash_state_create () =
  { ph_seg = None; ph_idx = -1; ph_data = ""; ph_start = 0;
    ph_lo = 0; ph_hi = 0; ph_bulk = false; ph_seg_data = "";
    ph_seg_lo = 0; ph_seg_hi = 0 }

(* Phase 43 verified-segment cache: a segment payload is
   read and verified in full on first touch (sub-chunk
   table for packed segments, frame trailer otherwise),
   then retained under a byte cap so a repeated sync /
   hash build in the same process does not re-read and
   re-verify the same immutable snapshot bytes.  Cleared
   wholesale past the cap and on snapshot replacement;
   trust model as the index-block arena (see the [db]
   field comment). *)
let seg_cache_cap = 32 * 1024 * 1024

let verified_segment_payload db fd seg =
  match Hashtbl.find_opt db.seg_cache seg.seg_offset with
  | Some data when String.length data = seg.seg_len -> data
  | _ ->
      let data =
        if seg.seg_chunks <> "" then begin
          let data =
            read_exact_at fd (seg.seg_offset + 4) seg.seg_len
          in
          let cb = seg.seg_chunk_bytes in
          let n_chunks = (seg.seg_len + cb - 1) / cb in
          for idx = 0 to n_chunks - 1 do
            let start = idx * cb in
            let len = min cb (seg.seg_len - start) in
            if
              idx * 8 >= String.length seg.seg_chunks
              || lane64_sub data start len
                 <> String.get_int64_be seg.seg_chunks (idx * 8)
            then raise (Corrupt "segment chunk checksum mismatch")
          done;
          data
        end
        else begin
          (* non-packed segment: verify the frame trailer
             over the whole payload before any byte is used *)
          let raw =
            read_exact_at fd (seg.seg_offset + 4) (seg.seg_len + 8)
          in
          if
            lane64_sub raw 0 seg.seg_len
            <> String.get_int64_be raw seg.seg_len
          then raise (Corrupt "segment frame checksum mismatch");
          String.sub raw 0 seg.seg_len
        end
      in
      if seg.seg_len <= seg_cache_cap then begin
        if db.seg_cache_bytes + seg.seg_len > seg_cache_cap then begin
          Hashtbl.clear db.seg_cache;
          db.seg_cache_bytes <- 0
        end;
        Hashtbl.replace db.seg_cache seg.seg_offset data;
        db.seg_cache_bytes <- db.seg_cache_bytes + seg.seg_len
      end;
      data

(* Load [seg]'s payload into the bulk buffer, verifying
   every sub-chunk against the directory chunk table
   (phase 43: through the verified-segment cache). *)
let packed_bulk_load db fd st seg =
  let data = verified_segment_payload db fd seg in
  st.ph_seg <- Some seg;
  st.ph_idx <- -1;
  st.ph_seg_data <- data;
  st.ph_seg_lo <- seg.seg_offset + 4;
  st.ph_seg_hi <- seg.seg_offset + 4 + seg.seg_len

let packed_row_hash_state db fd t st offset len =
  (* phase 43: bulk mode hashes in place from the verified
     segment payload (the hash-cache build walks every
     packed row; the per-chunk path below re-verified a
     256-byte chunk per row) *)
  if st.ph_bulk then begin
    if offset < st.ph_seg_lo || offset + len > st.ph_seg_hi then begin
      let seg = packed_segment_of db t offset len in
      packed_bulk_load db fd st seg
    end;
    lane64_sub st.ph_seg_data (offset - st.ph_seg_lo) len
  end
  else
  (* sequential rows usually share the verified chunk *)
  match st.ph_seg with
  | Some seg
    when offset >= seg.seg_offset + 4
         && offset + len <= seg.seg_offset + 4 + seg.seg_len ->
      let cb = seg.seg_chunk_bytes in
      let rel = offset - (seg.seg_offset + 4) in
      let first = rel / cb in
      if first = st.ph_idx && rel + len <= (first + 1) * cb then
        lane64_sub st.ph_data (st.ph_start + rel - (first * cb)) len
      else begin
        let last = (rel + len - 1) / cb in
        if first = last then begin
          let data, start, _len = verified_chunk db fd seg first in
          st.ph_idx <- first;
          st.ph_data <- data;
          st.ph_start <- start;
          lane64_sub data (start + rel - (first * cb)) len
        end
        else begin
          let h = lane_hasher_create () in
          for idx = first to last do
            let data, start, chunk_len =
              verified_chunk db fd seg idx
            in
            let chunk_rel = idx * cb in
            let from = max rel chunk_rel in
            let upto = min (rel + len) (chunk_rel + chunk_len) in
            lane_feed h data (start + from - chunk_rel) (upto - from)
          done;
          lane_hasher_final h
        end
      end
  | _ ->
      let seg = packed_segment_of db t offset len in
      st.ph_seg <- Some seg;
      st.ph_idx <- -1;
      (* retry with the segment resolved *)
      let cb = seg.seg_chunk_bytes in
      let rel = offset - (seg.seg_offset + 4) in
      let first = rel / cb in
      let last = (rel + len - 1) / cb in
      if first = last then begin
        let data, start, _len = verified_chunk db fd seg first in
        st.ph_idx <- first;
        st.ph_data <- data;
        st.ph_start <- start;
        lane64_sub data (start + rel - (first * cb)) len
      end
      else begin
        let h = lane_hasher_create () in
        for idx = first to last do
          let data, start, chunk_len = verified_chunk db fd seg idx in
          let chunk_rel = idx * cb in
          let from = max rel chunk_rel in
          let upto = min (rel + len) (chunk_rel + chunk_len) in
          lane_feed h data (start + from - chunk_rel) (upto - from)
        done;
        lane_hasher_final h
      end

let packed_row_hash_fd db fd t offset len =
  packed_row_hash_state db fd t (packed_hash_state_create ()) offset len

let entry_hash db t col key = function
  | Snap_row (_, _, Lane64 v) -> v
  | Snap_row (offset, len, Chunk64) ->
      packed_row_hash_fd db (snap_fd_for db t) t offset len
  | entry -> row_hash_for db (entry_row db t col key entry)

(* entry hash with the snapshot fd resolved once by the
   caller (sync streams hash every packed row; resolving
   the fd per row string-compared the base path) *)
let entry_hash_fd db fd t col key = function
  | Snap_row (_, _, Lane64 v) -> v
  | Snap_row (offset, len, Chunk64) ->
      packed_row_hash_fd db fd t offset len
  | entry -> row_hash_for db (entry_row db t col key entry)

let entry_hash_state db fd t st col key = function
  | Snap_row (_, _, Lane64 v) -> v
  | Snap_row (offset, len, Chunk64) ->
      packed_row_hash_state db fd t st offset len
  | entry -> row_hash_for db (entry_row db t col key entry)

(* Top-level cell-wise compare helpers (closures per
   cell cost more than the compare on small rows). *)
let rec packed_text_equal data start txt n i =
  if i + 8 <= n then
    String.get_int64_le txt i = String.get_int64_le data (start + i)
    && packed_text_equal data start txt n (i + 8)
  else if i < n then
    String.unsafe_get txt i = String.unsafe_get data (start + i)
    && packed_text_equal data start txt n (i + 1)
  else true

let rec packed_int_equal data pos i n k =
  k >= n
  || (Char.code data.[pos + 1 + k]
      = Int64.to_int
          (Int64.logand
             (Int64.shift_right i (8 * (n - 1 - k)))
             0xffL)
      && packed_int_equal data pos i n (k + 1))

let rec packed_cells_equal data pos limit = function
  | [] -> pos = limit
  | Null :: rest ->
      pos < limit && data.[pos] = '\000'
      && packed_cells_equal data (pos + 1) limit rest
  | Int i :: rest ->
      let n = int_byte_count i in
      pos + 1 + n <= limit
      && Char.code data.[pos] = n
      && packed_int_equal data pos i n 0
      && packed_cells_equal data (pos + 1 + n) limit rest
  | Text txt :: rest ->
      let n = String.length txt in
      if n <= 239 then
        pos + 1 + n <= limit
        && Char.code data.[pos] = 16 + n
        && packed_text_equal data (pos + 1) txt n 0
        && packed_cells_equal data (pos + 1 + n) limit rest
      else if pos < limit && data.[pos] = '\009' then begin
        let rec uv p shift acc =
          if p >= limit || shift > 28 then (acc, p, false)
          else
            let b = Char.code data.[p] in
            let acc = acc lor ((b land 0x7f) lsl shift) in
            if b land 0x80 = 0 then (acc, p + 1, true)
            else uv (p + 1) (shift + 7) acc
        in
        let v, p, ok = uv (pos + 1) 0 0 in
        ok && v = n && p + n <= limit
        && packed_text_equal data p txt n 0
        && packed_cells_equal data (p + n) limit rest
      end
      else false

(* Phase 42: is the packed row at [offset]/[len] exactly
   [row]?  Walk the candidate cells against the verified
   segment bytes in place (compact encoding is
   canonical, so this is row equality) -- no candidate
   serialization copy and no lane64 on either side,
   which together dominated the unchanged sync path.
   Sub-chunks still verify in full before any byte is
   compared, exactly as a fetch.  A row spanning
   sub-chunks falls back to hash compare. *)
let packed_row_equals_state db fd t st hasher offset len row =
  if
    st.ph_bulk && offset >= st.ph_seg_lo
    && offset + len <= st.ph_seg_hi
  then
    packed_cells_equal st.ph_seg_data (offset - st.ph_seg_lo)
      (offset - st.ph_seg_lo + len) row
  else if st.ph_bulk then begin
    let seg = packed_segment_of db t offset len in
    packed_bulk_load db fd st seg;
    packed_cells_equal st.ph_seg_data (offset - st.ph_seg_lo)
      (offset - st.ph_seg_lo + len) row
  end
  else if offset >= st.ph_lo && offset + len <= st.ph_hi then
    packed_cells_equal st.ph_data
      (st.ph_start + offset - st.ph_lo)
      (st.ph_start + offset - st.ph_lo + len)
      row
  else
  let seg =
    match st.ph_seg with
    | Some seg
      when offset >= seg.seg_offset + 4
           && offset + len <= seg.seg_offset + 4 + seg.seg_len ->
        seg
    | _ ->
        let seg = packed_segment_of db t offset len in
        st.ph_seg <- Some seg;
        st.ph_idx <- -1;
        seg
  in
  let cb = seg.seg_chunk_bytes in
  let rel = offset - (seg.seg_offset + 4) in
  let first = rel / cb in
  let last = (rel + len - 1) / cb in
  if first <> last then
    packed_row_hash_state db fd t st offset len
    = row_hash_for_with hasher db row
  else begin
    let data, start =
      if first = st.ph_idx then (st.ph_data, st.ph_start)
      else begin
        let data, start, chunk_len = verified_chunk db fd seg first in
        st.ph_idx <- first;
        st.ph_data <- data;
        st.ph_start <- start;
        st.ph_lo <- seg.seg_offset + 4 + (first * cb);
        st.ph_hi <- st.ph_lo + chunk_len;
        (data, start)
      end
    in
    let base = start + rel - (first * cb) in
    packed_cells_equal data base (base + len) row
  end

(* Logical (key, row hash) for every existing row.
   Raises [Corrupt] / [Unix_error]. *)
let existing_key_hashes db ki t col =
  match ki.ki_cache with
  | Some cache ->
      Hashtbl.fold
        (fun key entry acc ->
          (key, entry_hash db t col key entry) :: acc)
        cache []
  | None -> (
      match (ki.ki_snap, db.base_path) with
      | Some (offset, len), Some path when not t.snap_stale -> (
          match sorted_descriptor db ki path offset len with
          | Some si ->
              let acc = ref [] in
              Array.iteri
                (fun bi blk ->
                  let view =
                    block_view_for_probe db path offset si bi
                  in
                  List.iter
                    (fun (key, entry) ->
                      match entry with
                      | Snap_row (row_offset, _, _) -> (
                          match
                            Hashtbl.find_opt t.ov_replaced row_offset
                          with
                          | Some (Some row) -> (
                              match List.nth_opt row col with
                              | Some new_key ->
                                  acc :=
                                    (new_key, row_hash_for db row) :: !acc
                              | None ->
                                  raise
                                    (Corrupt
                                       "overlay row width mismatch"))
                          | Some None -> ()
                          | None ->
                              acc :=
                                (key, entry_hash db t col key entry)
                                :: !acc)
                      | Live_row _ | Overlay_row _ ->
                          acc :=
                            (key, entry_hash db t col key entry)
                            :: !acc)
                    (decode_block_all_entries si blk view))
                si.si_blocks;
              List.iter
                (fun row ->
                  match List.nth_opt row col with
                  | Some key -> acc := (key, row_hash_for db row) :: !acc
                  | None ->
                      raise (Corrupt "overlay row width mismatch"))
                t.ov_inserted;
              !acc
          | None -> (
              match index_cache_classified db ki t col with
              | Ok cache ->
                  Hashtbl.fold
                    (fun key entry acc ->
                      (key, entry_hash db t col key entry) :: acc)
                    cache []
              | Error e -> raise (Classified_error e)))
      | _ -> (
          match index_cache_classified db ki t col with
          | Ok cache ->
              Hashtbl.fold
                (fun key entry acc ->
                  (key, entry_hash db t col key entry) :: acc)
                cache []
          | Error e -> raise (Classified_error e)))

(* Phase 42 merge-join change detection.  The phase-35
   form built two hash tables (candidates + existing),
   materialized the existing (key, hash) list, and --
   on packed indexes -- fetched and parsed every
   existing row to hash it; on a 32k-row packed table
   that was ~45ms for an all-unchanged sync.  Now
   candidates validate into an array (key extracted
   once), sort by key only if not already sorted, and
   merge against the existing side streamed in key
   order: index blocks decoded entry-by-entry on a
   clean sorted segment (packed rows hashed in place
   from verified chunk bytes, 'U' rows from the entry
   checksum), the sorted existing list on
   overlay/cache/live tables, or per-candidate probes
   for a small subset.  No hash tables, no existing
   list on the clean path.  Semantics unchanged:
   duplicate candidate/existing keys error before any
   write, added/modified keys report in candidate
   order, deleted keys in key order, unchanged rows
   are never written. *)
(* Phase 86: change-detection classified errors, same
   contract as the keyed paths above. *)
let sync_rows_gen_classified db table key_column candidates ~full =
  match find_table db table with
  | None -> Error (classified Other_error ("no such table: " ^ table))
  | Some t -> (
      match column_index t.columns key_column with
      | None ->
          Error
            (classified Other_error
               ("no such column: " ^ table ^ "." ^ key_column))
      | Some col -> (
          match find_index db table key_column with
          | None ->
              Error
                (classified Other_error
                   ("no declared index on " ^ table ^ "." ^ key_column
                    ^ " (create_index first; change detection never \
                       scans rows)"))
          | Some ki -> (
              (* validate candidates before any write *)
              let n_cols = List.length t.columns in
              let cand = Array.of_list candidates in
              let n_cand = Array.length cand in
              let keys = Array.make n_cand Null in
              (* compact row sizes, filled during validation
                 for the whole-segment compare below *)
              let cand_sizes = Array.make n_cand 0 in
              (* one walk per row: width, cell bound, key *)
              let rec validate i =
                if i >= n_cand then Ok ()
                else
                  let rec walk j = function
                    | [] ->
                        if j = n_cols then Ok ()
                        else
                          Error
                            (classified Other_error
                               "sync_rows: column count mismatch")
                    | cell :: rest ->
                        if j = col then keys.(i) <- cell;
                        if full && db.base_format >= 5 then
                          cand_sizes.(i) <-
                            cand_sizes.(i) + cell_compact_size cell;
                        match cell with
                        | Text s
                          when String.length s > max_cell_bytes ->
                            Error
                              (classified Other_error
                                 ("cell over "
                                  ^ string_of_int max_cell_bytes
                                  ^ " bytes"))
                        | _ -> walk (j + 1) rest
                  in
                  match walk 0 cand.(i) with
                  | Error _ as e -> e
                  | Ok () -> validate (i + 1)
              in
              match validate 0 with
              | Error _ as e -> e
              | Ok () -> (
                  try
                    (* candidate order by key; already-sorted
                       candidates (the compiler shape) skip
                       the sort and the order array until the
                       merge path actually needs it *)
                    let sorted = ref true in
                    for i = 1 to n_cand - 1 do
                      let c = compare_cell keys.(i - 1) keys.(i) in
                      if c > 0 then sorted := false
                      else if c = 0 then
                        raise
                          (Failure
                             ("sync_rows: duplicate candidate \
                               key on " ^ table))
                    done;
                    let order =
                      if !sorted then [||]
                      else begin
                        let order =
                          Array.init n_cand (fun i -> i)
                        in
                        Array.sort
                          (fun a b ->
                            match compare_cell keys.(a) keys.(b) with
                            | 0 -> compare a b
                            | n -> n)
                          order;
                        for i = 1 to n_cand - 1 do
                          if
                            compare_cell keys.(order.(i - 1))
                              keys.(order.(i))
                            = 0
                          then
                            raise
                              (Failure
                                 ("sync_rows: duplicate candidate \
                                   key on " ^ table))
                        done;
                        order
                      end
                    in
                    (* Phase 43 whole-segment unchanged fast
                       path: a full sync whose candidates are
                       strictly key-sorted, count-equal and
                       byte-identical to the table's packed
                       segments is unchanged without decoding
                       a single index entry.  Phase 158
                       compares the candidates in place
                       against the verified segment payloads
                       instead of serializing them into a
                       segment-sized buffer to memcmp.
                       Candidate keys strictly increasing also
                       proves existing keys unique (the rows
                       are the same).  Any mismatch falls
                       through to the merge-join below, with
                       the segment cache already warm.  Gated
                       to packed tables whose segments fit
                       the verified-segment cache: for large-
                       row ('U') tables the entry-checksum
                       merge stays cheaper (measured). *)
                    let fast_unchanged =
                      if
                        full && !sorted && n_cand = t.row_count
                        && ki.ki_cache = None
                        && not t.snap_stale
                        && not (overlay_nonempty t)
                      then
                        match (t.snap, db.base_path, ki.ki_snap) with
                        | Some snap, Some path, Some _
                          when snap.st_format >= 5 ->
                            let total_rows =
                              Array.fold_left
                                (fun a seg -> a + seg.seg_rows)
                                0 snap.st_segments
                            in
                            let total_bytes =
                              Array.fold_left
                                (fun a seg -> a + seg.seg_len)
                                0 snap.st_segments
                            in
                            if
                              total_rows <> n_cand
                              || total_bytes > seg_cache_cap
                              || Array.exists
                                   (fun seg -> seg.seg_chunks = "")
                                   snap.st_segments
                            then None
                            else begin
                              let fd = base_fd db path in
                              let ci = ref 0 in
                              let ok = ref true in
                              Array.iter
                                (fun seg ->
                                  if !ok then begin
                                    let payload =
                                      verified_segment_payload db
                                        fd seg
                                    in
                                    (* phase 158: compare in
                                       place; the row length
                                       prefix must match the
                                       candidate size at its
                                       canonical varint width
                                       and the cells their
                                       canonical compact
                                       encodings, which is
                                       byte-identity with the
                                       serialization this
                                       replaced -- a malformed
                                       prefix is a mismatch,
                                       not an error, exactly
                                       as a memcmp mismatch
                                       fell through *)
                                    let seg_ok =
                                      seg.seg_len >= 5
                                      && payload.[0] = 'S'
                                      && u32_of_string payload 1
                                         = seg.seg_rows
                                      &&
                                      try
                                        let pos = ref 5 in
                                        let good = ref true in
                                        for _ = 1 to seg.seg_rows do
                                          if !good then begin
                                            let row_len, row_start =
                                              uvarint_at payload
                                                !pos seg.seg_len
                                            in
                                            let row_end =
                                              row_start + row_len
                                            in
                                            if
                                              row_len
                                              <> cand_sizes.(!ci)
                                              || row_start - !pos
                                                 <> uvarint_len
                                                      row_len
                                              || row_end > seg.seg_len
                                              || not
                                                   (packed_cells_equal
                                                      payload
                                                      row_start
                                                      row_end
                                                      cand.(!ci))
                                            then good := false
                                            else pos := row_end
                                          end;
                                          incr ci
                                        done;
                                        !good
                                        && !pos = seg.seg_len
                                      with Corrupt _ -> false
                                    in
                                    if seg_ok then
                                      db.sync_segment_inplace_compare_bytes <-
                                        db.sync_segment_inplace_compare_bytes
                                        + seg.seg_len
                                    else ok := false
                                  end)
                                snap.st_segments;
                              if !ok then Some n_cand else None
                            end
                        | _ -> None
                      else None
                    in
                    match fast_unchanged with
                    | Some unchanged_count ->
                        Ok
                          { added_keys = [];
                            modified_keys = [];
                            deleted_keys = [];
                            unchanged_count }
                    | None -> begin
                    let order =
                      if !sorted then
                        Array.init n_cand (fun i -> i)
                      else order
                    in
                    let hasher = lane_hasher_create () in
                    let ph_state = packed_hash_state_create () in
                    let fd_ref = ref None in
                    let get_fd () =
                      match !fd_ref with
                      | Some fd -> fd
                      | None ->
                          let fd = snap_fd_for db t in
                          fd_ref := Some fd;
                          fd
                    in
                    let added = ref [] in
                    let modified = ref [] in
                    let deleted = ref [] in
                    let unchanged = ref 0 in
                    let ci = ref 0 in
                    let prev_key = ref None in
                    let prev_matched = ref false in
                    (* one existing (key, hash) in key order;
                       [count_existing] is false for existing
                       rows outside a subset sync, whose
                       duplicates the probe form never saw *)
                    (* [entry] is [Some] on the streamed/probed
                       paths (packed rows compare cell-wise),
                       [None] with a precomputed [hash] on the
                       existing-list path *)
                    let on_existing key entry hash count_existing =
                      (* duplicate existing key: always an
                         error on a full sync; on a subset
                         sync only when it matches a
                         candidate (the probe form never saw
                         duplicates outside the subset) *)
                      (match !prev_key with
                       | Some prev
                         when compare_cell prev key = 0
                              && (count_existing || !prev_matched) ->
                           raise
                             (Failure
                                ("sync_rows: existing key is not \
                                  unique on " ^ table))
                       | _ -> ());
                      let rec advance () =
                        if !ci < n_cand then begin
                          let oi = order.(!ci) in
                          let c = compare_cell keys.(oi) key in
                          if c < 0 then begin
                            added := (oi, keys.(oi), cand.(oi)) :: !added;
                            incr ci;
                            advance ()
                          end
                          else if c = 0 then begin
                            let same =
                              match entry with
                              | Some (Snap_row (off, len, Chunk64)) ->
                                  packed_row_equals_state db
                                    (get_fd ()) t ph_state hasher
                                    off len cand.(oi)
                              | Some entry ->
                                  entry_hash_state db (get_fd ()) t
                                    ph_state col key entry
                                  = row_hash_for_with hasher db
                                      cand.(oi)
                              | None ->
                                  hash
                                  = row_hash_for_with hasher db
                                      cand.(oi)
                            in
                            if same then incr unchanged
                            else
                              modified :=
                                (oi, keys.(oi), cand.(oi)) :: !modified;
                            incr ci;
                            true
                          end
                          else begin
                            if full then deleted := key :: !deleted;
                            false
                          end
                        end
                        else begin
                          if full then deleted := key :: !deleted;
                          false
                        end
                      in
                      let matched = advance () in
                      prev_key := Some key;
                      prev_matched := matched
                    in
                    let clean_segment =
                      match (ki.ki_snap, db.base_path) with
                      | Some (offset, len), Some path
                        when (not t.snap_stale)
                             && ki.ki_cache = None
                             && not (overlay_nonempty t) -> (
                          match sorted_descriptor db ki path offset len with
                          | Some si -> Some (path, offset, si)
                          | None -> None)
                      | _ -> None
                    in
                    (match clean_segment with
                     | Some (path, offset, si)
                       when full || n_cand * 8 >= t.row_count ->
                         fd_ref := Some (base_fd db path);
                         ph_state.ph_bulk <- true;
                         Array.iteri
                           (fun bi blk ->
                             let view =
                               block_view_for_probe db path offset si bi
                             in
                             decode_block_entries_iter si blk view
                               (fun key entry ->
                                 on_existing key (Some entry) 0L full))
                           si.si_blocks
                     | _ ->
                         if full then begin
                           let existing =
                             Array.of_list
                               (existing_key_hashes db ki t col)
                           in
                           Array.sort
                             (fun (a, _) (b, _) -> compare_cell a b)
                             existing;
                           Array.iter
                             (fun (key, hash) ->
                               on_existing key None hash true)
                             existing
                         end
                         else
                           (* small subset: probe candidate keys
                              in key order *)
                           for i = 0 to n_cand - 1 do
                             let oi = order.(i) in
                             let key = keys.(oi) in
                             match
                               index_entries_for_key_classified db ki
                                 t col key
                             with
                             | Ok entries ->
                                 if entries = [] then begin
                                   (* no existing row: the merge
                                      pointer is exactly here *)
                                   added :=
                                     (oi, key, cand.(oi)) :: !added;
                                   incr ci;
                                   prev_key := Some key;
                                   prev_matched := true
                                 end
                                 else
                                   List.iter
                                     (fun entry ->
                                       on_existing key (Some entry) 0L
                                         true)
                                     entries
                             | Error e -> raise (Classified_error e)
                           done);
                    while !ci < n_cand do
                      let oi = order.(!ci) in
                      added := (oi, keys.(oi), cand.(oi)) :: !added;
                      incr ci
                    done;
                    let by_candidate_order lst =
                      lst
                      |> List.sort (fun (a, _, _) (b, _, _) ->
                             compare a b)
                      |> List.map (fun (_, key, row) -> (key, row))
                    in
                    let added = by_candidate_order !added in
                    let modified = by_candidate_order !modified in
                    let deleted = List.rev !deleted in
                    (* apply: deletes, updates, inserts *)
                    let apply () =
                      let step_delete =
                        if deleted = [] then Ok ()
                        else
                          Result.map ignore
                            (delete_many_by_key_classified db table
                               key_column deleted)
                      in
                      Result.bind step_delete (fun () ->
                          let step_update =
                            if modified = [] then Ok ()
                            else
                              Result.map ignore
                                (update_many_by_key_classified db
                                   table key_column
                                   (List.map
                                      (fun (key, row) ->
                                        (key, fun _ -> row))
                                      modified))
                          in
                          Result.bind step_update (fun () ->
                              let rec inserts = function
                                | [] -> Ok ()
                                | (_, row) :: rest -> (
                                    match insert db table row with
                                    | Ok () -> inserts rest
                                    | Error msg ->
                                        Error
                                          (classified Other_error
                                             msg))
                              in
                              inserts added))
                    in
                    Result.map
                      (fun () ->
                        { added_keys = List.map fst added;
                          modified_keys = List.map fst modified;
                          deleted_keys = deleted;
                          unchanged_count = !unchanged })
                      (apply ())
                    end
                  with
                  | Classified_error e -> Error e
                  | Failure msg ->
                      Error (classified Other_error msg)
                  | Corrupt msg ->
                      Error
                        (classified Corrupt_file
                           ("corrupt db file: " ^ msg))
                  | Unix.Unix_error (e, _, _) ->
                      Error
                        (classified Io_error
                           ("load: " ^ Unix.error_message e))))))

(* Full desired set: rows absent from [candidates] are
   deleted.  See the section comment above. *)
let sync_rows_gen db table key_column candidates ~full =
  Result.map_error classified_error_to_string
    (sync_rows_gen_classified db table key_column candidates ~full)

let sync_rows_classified db table key_column candidates =
  sync_rows_gen_classified db table key_column candidates ~full:true

let sync_rows db table key_column candidates =
  Result.map_error classified_error_to_string
    (sync_rows_classified db table key_column candidates)

(* Candidate subset: rows absent from [candidates] are
   left alone (never deleted). *)
let upsert_changed_rows_classified db table key_column candidates =
  sync_rows_gen_classified db table key_column candidates ~full:false

let upsert_changed_rows db table key_column candidates =
  Result.map_error classified_error_to_string
    (upsert_changed_rows_classified db table key_column candidates)

(* ---- phase 43 hash-only change detection ----

   [sync_hashes] is the hash-only twin of [sync_rows]:
   the caller supplies the full desired set as
   (key, row hash) pairs -- no row content is touched on
   the candidate side -- and gets back the same
   [keyed_change_set] classification (added / modified /
   deleted keys, unchanged count) without anything being
   written; the caller then writes the changed rows
   through [upsert_changed_rows] / [delete_many_by_key].
   This matches the sqlite hash-column comparison shape
   (SELECT key, hash ... compared against candidate
   hashes) that a compiler with precomputed definition
   hashes naturally has.

   The hash is [sync_row_hash]: lane64 over the row's
   serialized bytes in the base file's encoding (compact
   on DUCKDB5+, legacy fixed-width before), the same
   value [sync_rows] compares and 'U'/'V'/'W' index
   entries store.  A caller maintaining hashes across
   runs must recompute them if the base format upgrades
   (the encoding, hence the hash, changes).  Hash
   equality is treated as row equality, exactly as in
   [sync_rows]: lane64 is a corruption check, not a MAC
   (2^-64 accidental-collision bound, no adversarial
   resistance).

   Existing-side hashes come from the persisted index
   segment on a clean table (packed rows hashed in place
   from verified segment bytes, 'U' rows from the entry
   checksum) and are cached as parallel key/hash arrays
   in the db value, tagged by snapshot length, so a
   repeated unchanged check in a resident process is a
   key-array walk with no segment or index reads at all.
   The first check on a table pays the index decode +
   row hashing once.  Overlay / live / cache tables
   build the arrays uncached from the logical rows.
   Duplicate keys on either side error, as [sync_rows].
   [list_key_hashes] exposes the existing side as a list
   for callers that want to drive the comparison
   themselves. *)

let sync_row_hash db row = row_hash_for db row

(* Existing (keys, hashes) in key order.  Raises
   [Corrupt] / [Unix_error] / [Failure] (duplicate
   existing key). *)
let existing_key_hash_arrays db ki t col =
  let clean_segment =
    match (ki.ki_snap, db.base_path) with
    | Some (offset, len), Some path
      when (not t.snap_stale) && ki.ki_cache = None
           && not (overlay_nonempty t) -> (
        match sorted_descriptor db ki path offset len with
        | Some si -> Some (path, offset, si)
        | None -> None)
    | _ -> None
  in
  match clean_segment with
  | Some (path, offset, si) -> (
      let cache_key = (t.name, List.nth t.columns col) in
      match Hashtbl.find_opt db.sync_hash_cache cache_key with
      | Some (snapshot_len, keys, hashes)
        when snapshot_len = db.snapshot_len ->
          (keys, hashes)
      | _ -> (
          (* Phase 43 segment-walk build for packed tables:
             hash each row in place from the verified
             segment payloads and extract only the key
             cell, skipping the index-entry decode (which
             dominated the first hash check).  Only when
             segment order is already strictly key-sorted
             (the compiler shape); otherwise fall through
             to the index stream below. *)
          let walked =
            match t.snap with
            | Some snap when snap.st_format >= 5 ->
                let total_bytes =
                  Array.fold_left
                    (fun a seg -> a + seg.seg_len)
                    0 snap.st_segments
                in
                if
                  total_bytes > seg_cache_cap
                  || Array.exists
                       (fun seg -> seg.seg_chunks = "")
                       snap.st_segments
                then None
                else begin
                  let fd = base_fd db path in
                  let total_rows =
                    Array.fold_left
                      (fun a seg -> a + seg.seg_rows)
                      0 snap.st_segments
                  in
                  let keys = Array.make total_rows Null in
                  let hashes = Array.make total_rows 0L in
                  let idx = ref 0 in
                  let sorted = ref true in
                  let prev = ref None in
                  Array.iter
                    (fun seg ->
                      let payload =
                        verified_segment_payload db fd seg
                      in
                      if
                        seg.seg_len < 5 || payload.[0] <> 'S'
                        || u32_of_string payload 1 <> seg.seg_rows
                      then raise (Corrupt "segment header mismatch");
                      let pos = ref 5 in
                      for _ = 1 to seg.seg_rows do
                        let row_len, row_start =
                          uvarint_at payload !pos seg.seg_len
                        in
                        let row_end = row_start + row_len in
                        if row_end > seg.seg_len then
                          raise (Corrupt "segment row out of range");
                        let cur =
                          { data = payload; pos = row_start }
                        in
                        let key = ref Null in
                        for j = 0 to t.n_columns - 1 do
                          if j = col then
                            key := get_cell_compact cur
                          else skip_cell_compact cur
                        done;
                        if cur.pos <> row_end then
                          raise
                            (Corrupt "segment row shape mismatch");
                        (match !prev with
                         | Some prev_key
                           when compare_cell prev_key !key >= 0 ->
                             sorted := false
                         | _ -> ());
                        prev := Some !key;
                        keys.(!idx) <- !key;
                        hashes.(!idx) <-
                          lane64_sub payload row_start row_len;
                        incr idx;
                        pos := row_end
                      done;
                      if !pos <> seg.seg_len then
                        raise
                          (Corrupt "segment payload length mismatch"))
                    snap.st_segments;
                  if !sorted then Some (keys, hashes) else None
                end
            | _ -> None
          in
          match walked with
          | Some (keys, hashes) ->
              Hashtbl.replace db.sync_hash_cache cache_key
                (db.snapshot_len, keys, hashes);
              (keys, hashes)
          | None ->
          let fd = base_fd db path in
          let ph_state = packed_hash_state_create () in
          ph_state.ph_bulk <- true;
          let keys = ref [] in
          let hashes = ref [] in
          Array.iteri
            (fun bi blk ->
              let view =
                block_view_for_probe db path offset si bi
              in
              decode_block_entries_iter si blk view
                (fun key entry ->
                  keys := key :: !keys;
                  hashes :=
                    entry_hash_state db fd t ph_state col key entry
                    :: !hashes))
            si.si_blocks;
          let keys = Array.of_list (List.rev !keys) in
          let hashes = Array.of_list (List.rev !hashes) in
          Hashtbl.replace db.sync_hash_cache cache_key
            (db.snapshot_len, keys, hashes);
          (keys, hashes)))
  | None ->
      let pairs =
        Array.of_list (existing_key_hashes db ki t col)
      in
      Array.sort (fun (a, _) (b, _) -> compare_cell a b) pairs;
      (Array.map fst pairs, Array.map snd pairs)

let list_key_hashes_classified db table key_column =
  match find_table db table with
  | None -> Error (classified Other_error ("no such table: " ^ table))
  | Some t -> (
      match column_index t.columns key_column with
      | None ->
          Error
            (classified Other_error
               ("no such column: " ^ table ^ "." ^ key_column))
      | Some col -> (
          match find_index db table key_column with
          | None ->
              Error
                (classified Other_error
                   ("no declared index on " ^ table ^ "." ^ key_column
                    ^ " (create_index first; change detection never \
                       scans rows)"))
          | Some ki -> (
              try
                let keys, hashes =
                  existing_key_hash_arrays db ki t col
                in
                Ok
                  (Array.to_list
                     (Array.map2
                        (fun k h -> (k, h))
                        keys hashes))
              with
              | Classified_error e -> Error e
              | Failure msg -> Error (classified Other_error msg)
              | Corrupt msg ->
                  Error
                    (classified Corrupt_file
                       ("corrupt db file: " ^ msg))
              | Unix.Unix_error (e, _, _) ->
                  Error
                    (classified Io_error
                       ("load: " ^ Unix.error_message e)))))

let sync_hashes_classified db table key_column pairs =
  match find_table db table with
  | None -> Error (classified Other_error ("no such table: " ^ table))
  | Some t -> (
      match column_index t.columns key_column with
      | None ->
          Error
            (classified Other_error
               ("no such column: " ^ table ^ "." ^ key_column))
      | Some col -> (
          match find_index db table key_column with
          | None ->
              Error
                (classified Other_error
                   ("no declared index on " ^ table ^ "." ^ key_column
                    ^ " (create_index first; change detection never \
                       scans rows)"))
          | Some ki -> (
              try
                let cand = Array.of_list pairs in
                let n_cand = Array.length cand in
                let sorted = ref true in
                for i = 1 to n_cand - 1 do
                  let c =
                    compare_cell (fst cand.(i - 1)) (fst cand.(i))
                  in
                  if c > 0 then sorted := false
                  else if c = 0 then
                    raise
                      (Failure
                         ("sync_hashes: duplicate candidate key on "
                          ^ table))
                done;
                let order =
                  if !sorted then Array.init n_cand (fun i -> i)
                  else begin
                    let order = Array.init n_cand (fun i -> i) in
                    Array.sort
                      (fun a b ->
                        match
                          compare_cell (fst cand.(a)) (fst cand.(b))
                        with
                        | 0 -> compare a b
                        | n -> n)
                      order;
                    for i = 1 to n_cand - 1 do
                      if
                        compare_cell
                          (fst cand.(order.(i - 1)))
                          (fst cand.(order.(i)))
                        = 0
                      then
                        raise
                          (Failure
                             ("sync_hashes: duplicate candidate \
                               key on " ^ table))
                    done;
                    order
                  end
                in
                let ekeys, ehashes =
                  existing_key_hash_arrays db ki t col
                in
                let n_exist = Array.length ekeys in
                (* duplicate existing keys error, as sync_rows *)
                for i = 1 to n_exist - 1 do
                  if compare_cell ekeys.(i - 1) ekeys.(i) = 0 then
                    raise
                      (Failure
                         ("sync_hashes: existing key is not unique \
                           on " ^ table))
                done;
                let added = ref [] in
                let modified = ref [] in
                let deleted = ref [] in
                let unchanged = ref 0 in
                let ci = ref 0 in
                let ei = ref 0 in
                while !ci < n_cand && !ei < n_exist do
                  let oi = order.(!ci) in
                  let ckey, chash = cand.(oi) in
                  let c = compare_cell ckey ekeys.(!ei) in
                  if c < 0 then begin
                    added := (oi, ckey) :: !added;
                    incr ci
                  end
                  else if c > 0 then begin
                    deleted := ekeys.(!ei) :: !deleted;
                    incr ei
                  end
                  else begin
                    if chash = ehashes.(!ei) then incr unchanged
                    else modified := (oi, ckey) :: !modified;
                    incr ci;
                    incr ei
                  end
                done;
                while !ci < n_cand do
                  let oi = order.(!ci) in
                  added := (oi, fst cand.(oi)) :: !added;
                  incr ci
                done;
                while !ei < n_exist do
                  deleted := ekeys.(!ei) :: !deleted;
                  incr ei
                done;
                let by_candidate_order lst =
                  lst
                  |> List.sort (fun (a, _) (b, _) -> compare a b)
                  |> List.map snd
                in
                Ok
                  { added_keys = by_candidate_order !added;
                    modified_keys = by_candidate_order !modified;
                    deleted_keys = List.rev !deleted;
                    unchanged_count = !unchanged }
              with
              | Classified_error e -> Error e
              | Failure msg -> Error (classified Other_error msg)
              | Corrupt msg ->
                  Error
                    (classified Corrupt_file
                       ("corrupt db file: " ^ msg))
              | Unix.Unix_error (e, _, _) ->
                  Error
                    (classified Io_error
                       ("load: " ^ Unix.error_message e)))))

let list_key_hashes db table key_column =
  Result.map_error classified_error_to_string
    (list_key_hashes_classified db table key_column)

let sync_hashes db table key_column pairs =
  Result.map_error classified_error_to_string
    (sync_hashes_classified db table key_column pairs)

(* Phase 27 introspection: overlay entries (replaced /
   tombstoned snapshot rows + cold-inserted rows) currently
   held for [name] without materializing it. *)
let table_overlay_count db name =
  match find_table db name with
  | None -> 0
  | Some t ->
      Hashtbl.length t.ov_replaced + List.length t.ov_inserted

let () =
  keyed_batch_replay_hook :=
    fun db table key_column entries ->
      Result.map ignore
        (keyed_batch_classified db table key_column ~journal_it:false
           (List.map
              (fun (key, row) ->
                ( key,
                  Option.map (fun row _old -> row) row ))
              entries))

let () =
  keyed_lookup_hook :=
    fun db table column key ->
      match find_index db table column with
      | None -> None
      | Some _ -> Some (lookup_by db table column key)

(* Phase 42 gate: the typed getters probe only when a
   persisted segment still describes the table (clean or
   overlay-merged) or a hash cache is already built and
   maintained.  Otherwise [None] and the caller scans,
   exactly as before indexes were declared -- in
   particular a live table whose cache a delete/update
   just invalidated does not pay a hash rebuild per get,
   and a freshly declared index on an old file does not
   force a segment scan before its first snapshot. *)
let keyed_fast_ready db table column =
  match (find_table db table, find_index db table column) with
  | Some t, Some ki ->
      ki.ki_cache <> None
      || (ki.ki_snap <> None && not t.snap_stale)
  | _ -> false

let () =
  keyed_rows_hook :=
    fun db table column key ->
      if keyed_fast_ready db table column then
        Some (lookup_by db table column key)
      else None

let () =
  keyed_meta_hook :=
    fun db table column key ->
      if keyed_fast_ready db table column then
        Some (lookup_meta_by db table column key)
      else None

(* Phase 87: classified hook installs, same gating as
   their string twins. *)
let () =
  keyed_lookup_classified_hook :=
    fun db table column key ->
      match find_index db table column with
      | None -> None
      | Some _ -> Some (lookup_by_classified db table column key)

let () =
  keyed_rows_classified_hook :=
    fun db table column key ->
      if keyed_fast_ready db table column then
        Some (lookup_by_classified db table column key)
      else None

(* Phase 88: classified meta hook install, same gating. *)
let () =
  keyed_meta_classified_hook :=
    fun db table column key ->
      if keyed_fast_ready db table column then
        Some (lookup_meta_by_classified db table column key)
      else None

(* Phase 139: copy [len] bytes at [offset] from [src]
   to the same offset in [dst] with copy_file_range;
   returns the bytes copied (possibly short, loop) or
   -1 on any failure, the caller falls back to copying
   frames.  See lib/duck_stubs.c. *)
external copy_range :
  Unix.file_descr -> Unix.file_descr -> int -> int -> int
  = "ocaml_duck_copy_range"

(* Phase 139: kernel-copy the whole snapshot range
   [0, len) of the base file into the temp file, so
   reused frames are already at their offsets; false
   (with the temp possibly partially copied -- the
   caller truncates it) on any failure or stall. *)
let kernel_copy_snapshot old_fd fd len =
  let rec go done_ =
    if done_ >= len then true
    else
      let chunk = min (256 * 1024 * 1024) (len - done_) in
      let n = copy_range old_fd fd done_ chunk in
      if n <= 0 then false else go (done_ + n)
  in
  go 0

(* Phase 141: hole-punch [len] bytes at [offset] in
   [fd] (fallocate PUNCH_HOLE|KEEP_SIZE); false on any
   failure, the caller keeps the dead bytes.  See
   lib/duck_stubs.c. *)
external punch_hole : Unix.file_descr -> int -> int -> bool
  = "ocaml_duck_punch_hole"

let write_all fd data =
  let written = ref 0 in
  while !written < String.length data do
    let n =
      Unix.write_substring fd data !written (String.length data - !written)
    in
    if n = 0 then raise Short_write;
    written := !written + n
  done

(* phase 150: subrange variants for the streamed
   journal append (staging flushes and text bodies
   written as slices, never copied whole) *)
let write_all_sub fd data off len =
  let written = ref 0 in
  while !written < len do
    let n = Unix.write_substring fd data (off + !written) (len - !written) in
    if n = 0 then raise Short_write;
    written := !written + n
  done

let write_all_bytes fd data off len =
  let written = ref 0 in
  while !written < len do
    let n = Unix.write fd data (off + !written) (len - !written) in
    if n = 0 then raise Short_write;
    written := !written + n
  done

let clear_journal db =
  db.journal <- [];
  db.journal_bytes <- 0;
  db.journal_overflow <- false

(* Phase 82: snapshot temp files are unique per writer
   (pid + counter + time, O_EXCL).  The historical fixed
   [<path>.tmp] was shared by every concurrent snapshot
   writer: two compactions of a ~270 MB file interleaved
   their segment/index writes in one temp, the first to
   finish renamed the mixed temp over the live file, and
   the second kept writing its own offsets into the now
   live file before its rename failed ENOENT -- leaving
   a file whose index row checksum mismatches (bear's
   corruption, reproduced 3/10 concurrent-compact
   trials).  With a unique temp each writer renames its
   own complete snapshot atomically; concurrent direct
   writers can still lose each other's updates (last
   rename wins, still unsupported -- Duck_backend's lock
   is the supported multi-process path), but neither can
   leave a torn or mixed file.  A temp orphaned by
   kill -9 is likewise harmless: the next save picks a
   fresh name instead of truncating a stranger's temp. *)
let tmp_counter = ref 0

let open_unique_tmp path =
  let rec attempt n =
    if n <= 0 then
      raise (Unix.Unix_error (Unix.EEXIST, "open_unique_tmp", path));
    incr tmp_counter;
    let tmp =
      Printf.sprintf "%s.tmp.%d.%d.%d" path (Unix.getpid ())
        !tmp_counter
        (int_of_float (Unix.gettimeofday () *. 1e6) land 0xffffff)
    in
    match
      try
        Ok
          (Unix.openfile tmp
             [ Unix.O_WRONLY; Unix.O_CREAT; Unix.O_EXCL ] 0o600)
      with Unix.Unix_error (Unix.EEXIST, _, _) -> Error ()
    with
    | Ok fd -> (tmp, fd)
    | Error () -> attempt (n - 1)
  in
  attempt 100

(* Best-effort fsync of the containing directory after a
   rename, so the rename itself is durable, not just the
   file bytes (phase 82). *)
let fsync_dir path =
  try
    let fd = Unix.openfile (Filename.dirname path) [ Unix.O_RDONLY ] 0 in
    Fun.protect
      ~finally:(fun () -> Unix.close fd)
      (fun () -> Unix.fsync fd)
  with Unix.Unix_error _ -> ()

(* Atomic snapshot rewrite (also the compaction and migration
   path). *)
(* Atomic whole-file write (unique temp in same directory,
   fsync, rename, 0600); on failure the temp is removed and
   any existing file at [path] is untouched. *)
let write_atomic path data =
  let tmp = ref None in
  let unlink_tmp () =
    match !tmp with
    | Some t -> (try Unix.unlink t with Unix.Unix_error _ -> ())
    | None -> ()
  in
  try
    let tmp_name, fd = open_unique_tmp path in
    tmp := Some tmp_name;
    Fun.protect
      ~finally:(fun () -> Unix.close fd)
      (fun () ->
        write_all fd data;
        Unix.fsync fd);
    Unix.rename tmp_name path;
    fsync_dir path;
    (try Unix.chmod path 0o600 with Unix.Unix_error _ -> ());
    Ok ()
  with
  | Unix.Unix_error (e, _, _) ->
      unlink_tmp ();
      Error (classified Io_error (Unix.error_message e))
  | Short_write ->
      unlink_tmp ();
      Error (classified Io_error "short write")
  | Corrupt msg ->
      unlink_tmp ();
      Error (classified Other_error msg)

(* Phase 140: record the base file's stat fingerprint
   after this db value wrote its snapshot (every frame
   freshly built or verified while reusing) or appended
   a journal frame past a snapshot it had already
   verified.  One byte is read first so a relatime
   mount settles the atime (and with it ctime) update
   the next reader would otherwise cause, which would
   void the fingerprint before it is ever used; on a
   strictatime mount later reads still move ctime and
   the next compaction simply verifies, as before.
   Best-effort: any failure records [None] and
   verification runs exactly as phase 136/137. *)
let record_verified_base db path =
  db.verified_base <-
    (try
       let fd = Unix.openfile path [ Unix.O_RDONLY ] 0 in
       Fun.protect
         ~finally:(fun () -> Unix.close fd)
         (fun () ->
           let buf = Bytes.create 1 in
           ignore (Unix.read fd buf 0 1);
           let st = Unix.fstat fd in
           (* only fingerprint the file this db value
              believes is its base: a foreign rename in
              the window since the write must not lend
              its stat to unverified frames *)
           if
             db.base_ino = Some st.Unix.st_ino
             && st.Unix.st_size = db.base_len
           then
             Some
               ( st.Unix.st_ino,
                 st.Unix.st_size,
                 st.Unix.st_mtime,
                 st.Unix.st_ctime )
           else None)
     with Unix.Unix_error _ -> None)

(* Phase 143: index incremental merge for an append-only
   (phase 142 prefix-reuse) table.  The old index blocks
   entirely before the first appended key's insertion
   point are already byte-identical to the corresponding
   blocks of the canonical rebuild -- prefix row offsets
   never move, and a block's encoding depends only on
   its own entries -- so they splice verbatim into the
   new payload; the remaining old entries are decoded
   (covering metadata carried as its raw encoded bytes)
   and merge-sorted with the appended entries (old
   before appended on equal keys: appended sequence
   numbers are all larger), then re-encoded in the same
   'P'/'U' form.  The result is byte-identical to
   [prepare_index_payload] over all rows; only the sort
   and re-encode of the spliced blocks is saved.  Any
   doubt returns [None] and the caller rebuilds
   canonical: old payload not 'P'/'U', the mode would
   change under the canonical decision (packed table
   with a 'U' index may now fit 'P', unpacked with a
   'P' index), entry count or block shape not the
   canonical grouping, no whole block before the
   insertion point, a tail entry over the packed u8
   bound, or a tail 'U' block over the u16 offset
   bound.  The caller verifies the old frame's checksum
   before calling, so a corrupt old index fails the
   compaction instead of being masked by the rebuild,
   exactly like a corrupt prefix segment (phase 142).
   Returns the prepared (streaming) payload and
   the spliced block bytes. *)
exception Merge_fallback

type merge_entry = {
  me_key : cell;
  me_offset : int;
  me_len : int;
  me_checksum : int64; (* 'U' only; 0 in 'P' *)
  me_meta : string; (* raw compact metadata bytes *)
}

(* Phase 157: the merge reads the verified old index
   frame piecewise -- header+directory exact-size, one
   u32 per block, suffix blocks one at a time, copied
   blocks streamed at emit -- instead of retaining
   the whole old payload.  [old_fd]/[old_offset]/
   [old_len] locate the frame the caller just verified
   streamed; any doubt is [Merge_fallback] exactly as
   when the payload was in hand. *)
let prepare_merged_index ki col n_cols tp old_fd old_offset
    old_len base_rows =
  try
    (* phase 144: [tp_rows] may hold only the appended
       rows of a lazy table ([tp_base_rows] = [base_rows]
       then, 0 for a materialized plan); the row arrays
       are indexed by [seq - tp_base_rows] either way *)
    let n = tp.tp_base_rows + Array.length tp.tp_rows in
    let payload_start = old_offset + 4 in
    let mode =
      if old_len <= 0 then '\000'
      else
        try (read_exact_at old_fd payload_start 1).[0]
        with Corrupt _ -> raise Merge_fallback
    in
    if
      base_rows <= 0 || base_rows >= n
      || (mode <> 'P' && mode <> 'U')
      || (mode = 'P') <> tp.tp_packed
      || Array.length tp.tp_span_offsets <> n - tp.tp_base_rows
      || Array.length tp.tp_span_lens <> n - tp.tp_base_rows
      || (mode = 'U'
          && Bytes.length tp.tp_span_checksums
             <> 8 * (n - tp.tp_base_rows))
    then raise Merge_fallback;
    let si, blocks_start =
      try
        (* header+directory only, measured then read
           exact-size as in [sorted_descriptor] *)
        let chunk_len = min old_len 8192 in
        let chunk = read_exact_at old_fd payload_start chunk_len in
        let cur = { data = chunk; pos = 1 } in
        ignore (get_str cur);
        ignore (get_str cur);
        ignore (get_u32 cur);
        ignore (get_u32 cur);
        ignore (get_u32 cur);
        let dir_len = get_u32 cur in
        ignore (get_u32 cur);
        let needed = cur.pos + 16 + dir_len in
        if needed > old_len then raise Merge_fallback;
        let data =
          if needed <= chunk_len then String.sub chunk 0 needed
          else read_exact_at old_fd payload_start needed
        in
        parse_sorted_header data ki old_len
      with Corrupt _ -> raise Merge_fallback
    in
    let old_blocks = si.si_blocks in
    let n_old_blocks = Array.length old_blocks in
    if
      si.si_n <> base_rows
      || si.si_meta_cols <> n_cols - 1
      || si.si_packed <> (mode = 'P')
      || n_old_blocks
         <> (base_rows + index_block_entries - 1)
            / index_block_entries
    then raise Merge_fallback;
    (* canonical block layout: contiguous from
       [blocks_start] to the payload end, full blocks of
       [index_block_entries] except the last *)
    let expect_offset = ref blocks_start in
    Array.iteri
      (fun b blk ->
        let count =
          if b < n_old_blocks - 1 then index_block_entries
          else base_rows - (b * index_block_entries)
        in
        if
          blk.blk_offset <> !expect_offset
          || blk.blk_len < 4
          || (try
                u32_of_string
                  (read_exact_at old_fd
                     (payload_start + blk.blk_offset) 4)
                  0
                <> count
              with Corrupt _ -> true)
        then raise Merge_fallback;
        expect_offset := blk.blk_offset + blk.blk_len)
      old_blocks;
    if !expect_offset <> old_len then
      raise Merge_fallback;
    (* appended entries in canonical (key, seq) order *)
    let appended =
      Array.init (n - base_rows) (fun k ->
          let seq = base_rows + k in
          let j = seq - tp.tp_base_rows in
          let row = tp.tp_rows.(j) in
          let meta = Buffer.create 32 in
          List.iteri
            (fun j cell ->
              if j <> col then put_cell_meta_compact meta cell)
            row;
          ( seq,
            { me_key = List.nth row col;
              me_offset = tp.tp_span_offsets.(j);
              me_len = tp.tp_span_lens.(j);
              me_checksum =
                (if mode = 'U' then
                   Bytes.get_int64_be tp.tp_span_checksums (8 * j)
                 else 0L);
              me_meta = Buffer.contents meta } ))
    in
    Array.sort
      (fun (sa, a) (sb, b) ->
        let c = compare_cell a.me_key b.me_key in
        if c <> 0 then c else compare sa sb)
      appended;
    let appended = Array.map snd appended in
    (* whole old blocks whose last key the first appended
       key cannot reach (equal old keys sort before
       appended ones) splice verbatim *)
    let first_key = appended.(0).me_key in
    let full_blocks = base_rows / index_block_entries in
    let copy_blocks = ref 0 in
    while
      !copy_blocks < full_blocks
      && compare_cell old_blocks.(!copy_blocks).blk_last first_key
         <= 0
    do
      incr copy_blocks
    done;
    let copy_blocks = !copy_blocks in
    if copy_blocks = 0 then raise Merge_fallback;
    (* decode the remaining old entries *)
    let suffix = ref [] in
    let prev_key = ref None in
    for b = copy_blocks to n_old_blocks - 1 do
      let blk = old_blocks.(b) in
      (* one suffix block at a time; a canonical 'P'
         block is at most ~131 KiB and 'U' under
         64 KiB, so anything larger is not a frame this
         build wrote and falls back *)
      if blk.blk_len > 262144 then raise Merge_fallback;
      let block_data =
        try
          read_exact_at old_fd (payload_start + blk.blk_offset)
            blk.blk_len
        with Corrupt _ -> raise Merge_fallback
      in
      let base = 0 in
      let limit = blk.blk_len in
      let count = u32_of_string block_data base in
      let rels =
        if mode = 'P' then begin
          let rels = Array.make count 0 in
          let pos = ref (4 + count) in
          for k = 0 to count - 1 do
            rels.(k) <- !pos;
            pos := !pos + Char.code block_data.[base + 4 + k]
          done;
          if !pos <> blk.blk_len then raise Merge_fallback;
          rels
        end
        else
          Array.init count (fun i ->
              (Char.code block_data.[base + 4 + (2 * i)] lsl 8)
              lor Char.code block_data.[base + 5 + (2 * i)])
      in
      let rel_of i = rels.(i) in
      let prev_offset = ref 0 in
      for i = 0 to count - 1 do
        let rel = rel_of i in
        let entry_end =
          if i + 1 < count then base + rel_of (i + 1) else limit
        in
        let pos = base + rel in
        if pos < base || pos >= entry_end || entry_end > limit then
          raise Merge_fallback;
        let cur = { data = block_data; pos } in
        let key =
          try
            if mode = 'P' && block_data.[pos] = '\010' then begin
              cur.pos <- pos + 1;
              match blk.blk_first with
              | Int base_key ->
                  Int (Int64.add base_key (get_zigzag cur))
              | _ -> raise Merge_fallback
            end
            else get_cell_compact cur
          with Corrupt _ -> raise Merge_fallback
        in
        (match !prev_key with
         | Some prev when compare_cell prev key > 0 ->
             raise Merge_fallback
         | _ -> ());
        prev_key := Some key;
        let p = cur.pos in
        if p > entry_end then raise Merge_fallback;
        let row_offset, p =
          try
            if i mod 16 = 0 then uvarint_at block_data p entry_end
            else begin
              let d, p = zigzag_at block_data p entry_end in
              (!prev_offset + d, p)
            end
          with Corrupt _ -> raise Merge_fallback
        in
        prev_offset := row_offset;
        let row_len, p =
          try uvarint_at block_data p entry_end
          with Corrupt _ -> raise Merge_fallback
        in
        if row_offset < 0 || row_len < 1 then raise Merge_fallback;
        let checksum, p =
          if mode = 'U' then begin
            if p + 8 > entry_end then raise Merge_fallback;
            (String.get_int64_be block_data p, p + 8)
          end
          else (0L, p)
        in
        suffix :=
          { me_key = key;
            me_offset = row_offset;
            me_len = row_len;
            me_checksum = checksum;
            me_meta = String.sub block_data p (entry_end - p) }
          :: !suffix
      done
    done;
    let suffix = Array.of_list (List.rev !suffix) in
    if Array.length suffix <> base_rows - (copy_blocks * index_block_entries)
    then raise Merge_fallback;
    (* stable merge: old entries before appended on equal
       keys, matching the canonical (key, seq) order *)
    let tail =
      Array.make (Array.length suffix + Array.length appended)
        appended.(0)
    in
    let i = ref 0 and j = ref 0 and k = ref 0 in
    while !k < Array.length tail do
      if
        !j >= Array.length appended
        || (!i < Array.length suffix
            && compare_cell suffix.(!i).me_key appended.(!j).me_key
               <= 0)
      then begin
        tail.(!k) <- suffix.(!i);
        incr i
      end
      else begin
        tail.(!k) <- appended.(!j);
        incr j
      end;
      incr k
    done;
    let n_tail = Array.length tail in
    let n_tail_blocks =
      (n_tail + index_block_entries - 1) / index_block_entries
    in
    let n_blocks = copy_blocks + n_tail_blocks in
    (* exact tail entry lengths, canonical form *)
    let entry_len b i e =
      let start = b * index_block_entries in
      let base_key = tail.(start).me_key in
      let key_len =
        if mode = 'P' then
          match (base_key, e.me_key) with
          | Int base_v, Int cur ->
              1 + zigzag_len64 (Int64.sub cur base_v)
          | _ -> cell_compact_size e.me_key
        else cell_compact_size e.me_key
      in
      let offset_len =
        if i mod 16 = 0 then uvarint_len e.me_offset
        else
          zigzag_len64
            (Int64.of_int (e.me_offset - tail.(start + i - 1).me_offset))
      in
      key_len + offset_len + uvarint_len e.me_len
      + (if mode = 'U' then 8 else 0)
      + String.length e.me_meta
    in
    let tail_lengths = Array.make n_tail 0 in
    let tail_block_lens =
      Array.init n_tail_blocks (fun b ->
          let start = b * index_block_entries in
          let count = min index_block_entries (n_tail - start) in
          let entries = ref 0 in
          for i = 0 to count - 1 do
            let len = entry_len b i tail.(start + i) in
            if mode = 'P' && len > 255 then raise Merge_fallback;
            tail_lengths.(start + i) <- len;
            entries := !entries + len
          done;
          let block_len =
            4 + ((if mode = 'P' then 1 else 2) * count) + !entries
          in
          if mode = 'U' && block_len >= 65536 then
            raise Merge_fallback;
          block_len)
    in
    let copied_bytes =
      let acc = ref 0 in
      for b = 0 to copy_blocks - 1 do
        acc := !acc + old_blocks.(b).blk_len
      done;
      !acc
    in
    let dir_len =
      let acc = ref 0 in
      for b = 0 to copy_blocks - 1 do
        acc :=
          !acc + cell_compact_size old_blocks.(b).blk_first
          + cell_compact_size old_blocks.(b).blk_last + 16
      done;
      for b = 0 to n_tail_blocks - 1 do
        let start = b * index_block_entries in
        let count = min index_block_entries (n_tail - start) in
        acc :=
          !acc + cell_compact_size tail.(start).me_key
          + cell_compact_size tail.(start + count - 1).me_key + 16
      done;
      !acc
    in
    (* phase 149: prepare the merged payload for
       streaming emission instead of splicing it into
       one whole [Bytes]: copied blocks emit as slices
       of the old frame with their known checksums,
       tail blocks encode twice through the staging
       buffer (directory checksum pass, then emit) *)
    let block_lens =
      Array.init n_blocks (fun b ->
          if b < copy_blocks then old_blocks.(b).blk_len
          else tail_block_lens.(b - copy_blocks))
    in
    let first_keys =
      Array.init n_blocks (fun b ->
          if b < copy_blocks then old_blocks.(b).blk_first
          else tail.((b - copy_blocks) * index_block_entries).me_key)
    in
    let last_keys =
      Array.init n_blocks (fun b ->
          if b < copy_blocks then old_blocks.(b).blk_last
          else begin
            let start = (b - copy_blocks) * index_block_entries in
            let count =
              min index_block_entries (n_tail - start)
            in
            tail.(start + count - 1).me_key
          end)
    in
    let known_checksums =
      Array.init n_blocks (fun b ->
          if b < copy_blocks then
            Some old_blocks.(b).blk_checksum
          else None)
    in
    let emit_block st b =
      let tb = b - copy_blocks in
      let start = tb * index_block_entries in
      let count = min index_block_entries (n_tail - start) in
      let header_bytes =
        4 + ((if mode = 'P' then 1 else 2) * count)
      in
      Bytes.set_int32_be st.is_scratch 0 (Int32.of_int count);
      let rel = ref header_bytes in
      for i = 0 to count - 1 do
        let len = tail_lengths.(start + i) in
        if mode = 'P' then
          Bytes.set st.is_scratch (4 + i) (Char.chr len)
        else
          Bytes.set_uint16_be st.is_scratch (4 + (2 * i)) !rel;
        rel := !rel + len
      done;
      assert (!rel = tail_block_lens.(tb));
      index_staging_scratch st header_bytes;
      let base_key = tail.(start).me_key in
      let prev_offset = ref 0 in
      for i = 0 to count - 1 do
        let e = tail.(start + i) in
        (if mode = 'P' then
           match (base_key, e.me_key) with
           | Int base_v, Int cur ->
               Bytes.set st.is_scratch 0 '\010';
               index_staging_scratch st
                 (write_zigzag_bytes st.is_scratch 1
                    (Int64.sub cur base_v))
           | _ -> emit_cell_compact_staged st e.me_key
         else emit_cell_compact_staged st e.me_key);
        if i mod 16 = 0 then
          index_staging_scratch st
            (write_uvarint_bytes st.is_scratch 0 e.me_offset)
        else
          index_staging_scratch st
            (write_zigzag_bytes st.is_scratch 0
               (Int64.of_int (e.me_offset - !prev_offset)));
        prev_offset := e.me_offset;
        index_staging_scratch st
          (write_uvarint_bytes st.is_scratch 0 e.me_len);
        if mode = 'U' then begin
          Bytes.set_int64_be st.is_scratch 0 e.me_checksum;
          index_staging_scratch st 8
        end;
        index_staging_add st e.me_meta 0
          (String.length e.me_meta)
      done
    in
    let copy_buf = Bytes.create dir_stream_chunk in
    let copy_buf_str = Bytes.unsafe_to_string copy_buf in
    let emit_copied emit b =
      let blk = old_blocks.(b) in
      let rec go done_ =
        if done_ < blk.blk_len then begin
          let want =
            min dir_stream_chunk (blk.blk_len - done_)
          in
          read_exact_into_at_off old_fd
            (payload_start + blk.blk_offset + done_) copy_buf 0
            want;
          emit copy_buf_str 0 want;
          go (done_ + want)
        end
      in
      go 0
    in
    Some
      ( assemble_prepared_index ~mode ~wide_dir:false ki n
          n_cols ~dir_len ~block_lens ~first_keys ~last_keys
          ~known_checksums ~emit_block
          ~emit_copied:(Some emit_copied),
        copied_bytes, old_len )
  with Merge_fallback -> None

(* Phase 136 reuse candidates for a snapshot rewrite of
   the base file itself: verify the file on disk is still
   the base this db loaded (inode, size, magic, header
   and directory frame checksums, directory snapshot end)
   and return a per-table eligibility predicate plus the
   old directory length.  Any doubt returns [None] and
   the rewrite takes the historical full path, whose
   materialize guards then produce exactly the errors
   they always did (replaced base, corrupt segment).
   A table is eligible for whole-table reuse only when
   nothing since the base snapshot can have changed its
   logical rows: still lazy with empty overlay, or
   materialized with a recorded [base_layout] (phase
   137; cleared at every row-mutation site, in-memory
   row count re-checked), not stale, no pending journal
   op naming it, segment row counts matching, every
   declared index carrying a persisted frame inside
   the snapshot, segment frames inside the snapshot
   past the old directory, and chunk tables either all
   absent (unpacked) or all exactly the DUCKDB7
   sub-chunk tables (packed).  Phase 142: a table that
   only grew by appends -- insert-only lazy overlay, or
   materialized with a base layout that pure inserts
   kept (every other mutation still clears it) and
   more rows than the snapshot, no pending journal op
   but inserts -- is eligible for prefix segment reuse
   instead; its indexes rebuild, so no persisted index
   frame is required and the stale flag (set by the
   appends themselves) does not disqualify it.  The
   plan re-checks packed match, prefix payload lengths
   and the fragmentation bound before reusing. *)
let reuse_candidates db path =
  if
    db.base_format <> 7 || db.base_path <> Some path
    || db.snapshot_len <= 0
  then None
  else
    match db.base_ino with
    | None -> None
    | Some ino -> (
        let fd_ref = ref None in
        try
          let fd = Unix.openfile path [ Unix.O_RDONLY ] 0 in
          fd_ref := Some fd;
          let st = Unix.fstat fd in
          if
            st.Unix.st_ino <> ino
            || not
                 (st.Unix.st_size = db.base_len
                 || (db.base_torn && st.Unix.st_size > db.base_len))
          then raise Exit;
          if read_exact_at fd 0 (String.length magic_v7) <> magic_v7
          then raise Exit;
          let dir_offset = String.length magic_v7 + 4 + 5 + 8 in
          let header = read_frame_at 7 fd (String.length magic_v7) 5 in
          if
            header.[0] <> 'H'
            || u32_of_string header 1 <> db.schema_version
          then raise Exit;
          let old_dir_len =
            u32_of_string (read_exact_at fd dir_offset 4) 0
          in
          if old_dir_len < 1 || old_dir_len > max_record_bytes then
            raise Exit;
          (* phase 147: verify the old directory frame by
             streaming it through a bounded buffer; only
             its head ('G' plus the snapshot end) is kept.
             A kernel-copied preserving rewrite later
             diffs the new directory against bounded
             refills from this fd (phase 145), so no
             directory-sized string is materialized or
             retained *)
          let dir_head =
            stream_verify_frame fd dir_offset old_dir_len
          in
          if
            String.length dir_head < 9
            || dir_head.[0] <> 'G'
            || String.get_int64_be dir_head 1
               <> Int64.of_int db.snapshot_len
          then raise Exit;
          let old_dir_end = dir_offset + 4 + old_dir_len + 8 in
          if old_dir_end > db.snapshot_len then raise Exit;
          let touched = Hashtbl.create 16 in
          let touched_noninsert = Hashtbl.create 16 in
          List.iter
            (fun op ->
              Hashtbl.replace touched (journal_op_table op) ();
              match op with
              | JInsert _ -> ()
              | _ ->
                  Hashtbl.replace touched_noninsert
                    (journal_op_table op) ())
            db.journal;
          let frame_inside offset len =
            offset >= old_dir_end && len >= 1
            && len <= max_record_bytes
            && offset + 4 + len + 8 <= db.snapshot_len
          in
          (* phase 143: the directory's index frames, so an
             append-only table's old index can merge even
             when a live insert already cleared [ki_snap]
             (which must keep meaning "describes the
             current table" for lookups).  Phase 147: parsed
             in a bounded-buffer pass that seeks over the
             chunk tables; a directory that does not parse
             cleanly simply offers no merge and reuse
             decisions are unchanged *)
          let index_frames =
            stream_directory_index_frames fd dir_offset
              old_dir_len frame_inside
          in
          let reuse t =
            let layout, append_only =
              match t.snap with
              | Some st when t.rows = [] ->
                  ( Some st,
                    Hashtbl.length t.ov_replaced = 0
                    && t.ov_inserted <> [] && not t.snap_stale )
              | None -> (
                  match t.base_layout with
                  | Some st
                    when List.length t.rows = t.row_count
                         && not (overlay_nonempty t) ->
                      (Some st, true)
                  | _ -> (None, false))
              | Some _ -> (None, false)
            in
            match layout with
            | Some st
              when st.st_path = path && st.st_format = 7
                   && st.st_ino = Some ino ->
                let segments = st.st_segments in
                let base_rows =
                  Array.fold_left
                    (fun acc seg -> acc + seg.seg_rows)
                    0 segments
                in
                let rows_ok = base_rows = t.row_count in
                let segments_ok =
                  Array.for_all
                    (fun seg ->
                      frame_inside seg.seg_offset seg.seg_len
                      && (seg.seg_chunks = ""
                         || (seg.seg_chunk_bytes = seg_chunk_bytes
                            && String.length seg.seg_chunks
                               = ((seg.seg_len + seg_chunk_bytes - 1)
                                  / seg_chunk_bytes)
                                 * 8)))
                    segments
                in
                let packed_flags =
                  Array.map (fun seg -> seg.seg_chunks <> "") segments
                in
                let packed_consistent =
                  Array.length packed_flags = 0
                  || Array.for_all
                       (fun f -> f = packed_flags.(0))
                       packed_flags
                in
                let indexes_ok =
                  List.for_all
                    (fun ki ->
                      ki.ki_table <> t.name
                      ||
                      match ki.ki_snap with
                      | Some (offset, len) ->
                          frame_inside offset len
                          && column_index t.columns ki.ki_column
                             <> None
                      | None -> false)
                    db.indexes
                in
                if
                  rows_ok && segments_ok && packed_consistent
                  && indexes_ok && not t.snap_stale
                  && not (overlay_nonempty t)
                  && not (Hashtbl.mem touched t.name)
                then Full_reuse segments
                else if
                  append_only && segments_ok && packed_consistent
                  && Array.length segments > 0 && base_rows > 0
                  && base_rows < t.row_count
                  && not (Hashtbl.mem touched_noninsert t.name)
                then Prefix_reuse segments
                else No_reuse
            | _ -> No_reuse
          in
          (* phase 140: the verification read of reused
             frames may be skipped only while the base
             file is stat-identical to the file whose
             snapshot this db value wrote or verified;
             size must also be exactly [base_len], so a
             torn tail or a foreign append voids it *)
          let verify_skippable =
            match db.verified_base with
            | Some (fino, fsize, fmtime, fctime) ->
                fino = ino && fsize = st.Unix.st_size
                && fsize = db.base_len
                && fmtime = st.Unix.st_mtime
                && fctime = st.Unix.st_ctime
            | None -> false
          in
          Some (fd, old_dir_len, reuse, verify_skippable,
                index_frames)
        with _ ->
          (match !fd_ref with
           | Some fd -> (try Unix.close fd with Unix.Unix_error _ -> ())
           | None -> ());
          None)

let save_snapshot db path =
  let tmp = ref None in
  let unlink_tmp () =
    match !tmp with
    | Some t -> (try Unix.unlink t with Unix.Unix_error _ -> ())
    | None -> ()
  in
  let reuse_ctx = reuse_candidates db path in
  let close_old () =
    match reuse_ctx with
    | Some (fd, _, _, _, _) ->
        (try Unix.close fd with Unix.Unix_error _ -> ())
    | None -> ()
  in
  try
    (* phase 136: try the offset-preserving reuse layout;
       fall back to the contiguous full rewrite when
       nothing is reusable, the directory would grow into
       the reused frames, or dead bytes from superseded
       frames pass the reclaim threshold.  Phase 138: the
       directory may grow past its old slot into the
       reserved slack (or dead head frames) as long as
       its new end stays at or before the first reused
       frame; growth past that still falls back, and the
       fallback re-reserves slack *)
    let plan, dead_bytes =
      match reuse_ctx with
      | Some (_, _old_dir_len, reuse, _, _) ->
          let plan =
            snapshot_plan_gen db ~reuse
              ~preserve_from:(Some db.snapshot_len)
          in
          let dead =
            db.snapshot_len - plan.pl_dir_offset
            - (4 + plan.pl_dir_len + 8)
            - plan.pl_reused_bytes
          in
          let first_reused =
            List.fold_left
              (fun acc tp ->
                let acc =
                  Array.fold_left
                    (fun a seg -> min a seg.seg_offset)
                    acc tp.tp_prefix_reuse
                in
                match tp.tp_reuse with
                | None -> acc
                | Some segments ->
                    Array.fold_left
                      (fun a seg -> min a seg.seg_offset)
                      acc segments)
              (List.fold_left
                 (fun acc (_, _, _, reuse_frame) ->
                   match reuse_frame with
                   | Some (offset, _) -> min acc offset
                   | None -> acc)
                 db.snapshot_len plan.pl_indexes)
              plan.pl_tables
          in
          if
            plan.pl_reused_bytes > 0
            && plan.pl_dir_offset + 4 + plan.pl_dir_len + 8
               <= first_reused
            && dead >= 0
            && not (dead > 1024 * 1024 && dead * 4 > plan.pl_reused_bytes)
          then (plan, dead)
          else (snapshot_plan db, 0)
      | None -> (snapshot_plan db, 0)
    in
    let preserving = plan.pl_reused_bytes > 0 in
    let tmp_name, fd = open_unique_tmp path in
    tmp := Some tmp_name;
    let snapshot_end = ref 0 in
    let kernel_copied = ref false in
    let verify_skipped = ref false in
    (* phase 142: reused frame bytes read back despite a
       matching fingerprint, to fill per-row index
       checksums of prefix segments; subtracted from
       the verify-skipped share *)
    let verify_read_bytes = ref 0 in
    (* phase 143: old index block bytes spliced verbatim
       into rebuilt index payloads of append-only tables *)
    let index_merged_bytes = ref 0 in
    (* phase 157: old index payload bytes of successful
       merges, read piecewise instead of retained whole *)
    let index_merge_old_streamed = ref 0 in
    (* phase 145: directory frame bytes the kernel copy
       already placed byte-identically, not rewritten *)
    let directory_skipped = ref 0 in
    (* phase 146: directory payload bytes emitted
       piecewise, never materialized as one string *)
    let directory_streamed = ref 0 in
    (* phase 147: old directory frame bytes verified,
       parsed and diffed through a bounded buffer, never
       materialized or retained; the accepted frame
       length, 0 when no reuse context was accepted *)
    let directory_old_streamed =
      match reuse_ctx with
      | Some (_, old_dir_len, _, _, _) -> 4 + old_dir_len + 8
      | None -> 0
    in
    (* phase 148: rebuilt segment payload bytes emitted
       piecewise, never materialized whole *)
    let segment_streamed = ref 0 in
    (* phase 149: rebuilt index payload bytes emitted
       piecewise, never materialized whole *)
    let index_streamed = ref 0 in
    (* phase 151: old frame bytes whose checksum
       verification streamed through a bounded buffer
       instead of materializing the frame whole *)
    let old_frame_streamed = ref 0 in
    let hole_punched = ref 0 in
    let index_segments = ref [] in
    Fun.protect
      ~finally:(fun () -> Unix.close fd)
      (fun () ->
        (* phase 43: build/write/drop one payload at a
           time (phases 146-149: segment, index and
           directory payloads stream piecewise); the
           directory frame slot is reserved and
           filled last by seeking back (its length is known
           from the plan, its contents need the index
           offsets).  A failure anywhere leaves only the
           temp file, removed by the handler below. *)
        let pos = ref 0 in
        let len_buf = Bytes.create 4 in
        (* phase 148: write one rebuilt segment frame
           streaming its payload through the bounded
           staging buffer in [emit_segment_payload];
           the trailer comes back from the incremental
           lane64 the flushes fed *)
        let write_sub s off len =
          let written = ref 0 in
          while !written < len do
            let n =
              Unix.write_substring fd s (off + !written)
                (len - !written)
            in
            if n = 0 then raise Short_write;
            written := !written + n
          done
        in
        let write_segment_frame tp si =
          let _, _, payload_len = tp.tp_segments.(si) in
          ignore (Unix.lseek fd !pos Unix.SEEK_SET);
          Bytes.set_int32_be len_buf 0
            (Int32.of_int payload_len);
          write_all fd (Bytes.unsafe_to_string len_buf);
          let trailer = emit_segment_payload tp si write_sub in
          write_all fd trailer;
          segment_streamed := !segment_streamed + payload_len;
          pos := !pos + 4 + payload_len + 8
        in
        (* phase 149: write one rebuilt index frame
           streaming its prepared payload pieces; the
           trailer is the incremental lane64 over the
           pieces, exactly the whole-payload trailer *)
        let write_index_frame prepared =
          ignore (Unix.lseek fd !pos Unix.SEEK_SET);
          Bytes.set_int32_be len_buf 0
            (Int32.of_int prepared.pi_len);
          write_all fd (Bytes.unsafe_to_string len_buf);
          let lane = lane64_stream_create prepared.pi_len in
          let emitted = ref 0 in
          prepared.pi_emit (fun s off len ->
              lane64_stream_feed lane s off len;
              emitted := !emitted + len;
              write_sub s off len);
          assert (!emitted = prepared.pi_len);
          write_all fd (lane64_stream_finish lane);
          index_streamed := !index_streamed + prepared.pi_len;
          pos := !pos + 4 + prepared.pi_len + 8
        in
        (* phase 145/146/147: write the directory frame.
           The payload is emitted as pieces
           ([emit_directory_pieces]) and never
           materialized as one string; the trailer is
           an incremental lane64 over the pieces.  On a
           kernel-copied preserving rewrite the old
           directory frame -- verified by the reuse
           check -- is already in the temp file at the
           same offset, so a first pass diffs the pieces
           against it, read back from the base file
           through a bounded buffer (phase 147: the
           frame is not retained), and only the
           differing runs are then written from a second
           emission (identical gaps of up to 64 bytes
           coalesced into the run, a growth tail past
           the old frame written as one run); the result
           is byte-identical to the whole-frame write.
           A directory that changed in more than half
           its bytes, the frame-copy fallback and full
           rewrites write every piece sequentially,
           exactly the bytes the whole-frame write
           wrote *)
        let write_directory snapshot_end index_offsets =
          let payload_len = plan.pl_dir_len in
          directory_streamed := payload_len;
          let prefix = Bytes.create 4 in
          Bytes.set_int32_be prefix 0 (Int32.of_int payload_len);
          let prefix = Bytes.unsafe_to_string prefix in
          let write_sub s off len =
            let written = ref 0 in
            while !written < len do
              let n =
                Unix.write_substring fd s (off + !written)
                  (len - !written)
              in
              if n = 0 then raise Short_write;
              written := !written + n
            done
          in
          let write_whole () =
            ignore (Unix.lseek fd plan.pl_dir_offset Unix.SEEK_SET);
            write_all fd prefix;
            let lane = lane64_stream_create payload_len in
            let emitted = ref 0 in
            emit_directory_pieces plan snapshot_end index_offsets
              (fun s off len ->
                lane64_stream_feed lane s off len;
                emitted := !emitted + len;
                write_sub s off len);
            assert (!emitted = payload_len);
            write_all fd (lane64_stream_finish lane)
          in
          match (!kernel_copied, reuse_ctx) with
          | true, Some (old_fd, old_dir_len, _, _, _) ->
              let new_len = 4 + payload_len + 8 in
              let old_len = 4 + old_dir_len + 8 in
              let old_dir_offset =
                String.length magic_v7 + 4 + 5 + 8
              in
              let lane = lane64_stream_create payload_len in
              let frame_pos = ref 0 in
              let runs = ref [] in
              let run_start = ref (-1) in
              let last_diff = ref (-1) in
              let mark_diff i =
                if !run_start < 0 then run_start := i
                else if i - !last_diff > 65 then begin
                  runs := (!run_start, !last_diff + 1) :: !runs;
                  run_start := i
                end;
                last_diff := i
              in
              (* phase 147: the old frame bytes come from
                 bounded refills over the base file, in
                 frame order, instead of a retained
                 string; a short read is corruption, as
                 the frame was verified whole by the
                 reuse check *)
              let old_buf = Bytes.create dir_stream_chunk in
              let old_buf_start = ref 0 in
              let old_buf_len = ref 0 in
              let refill_old i =
                let want = min dir_stream_chunk (old_len - i) in
                ignore
                  (Unix.lseek old_fd (old_dir_offset + i)
                     Unix.SEEK_SET);
                let rec go got =
                  if got < want then begin
                    let n =
                      Unix.read old_fd old_buf got (want - got)
                    in
                    if n = 0 then raise (Corrupt "truncated");
                    go (got + n)
                  end
                in
                go 0;
                old_buf_start := i;
                old_buf_len := want
              in
              let scan s off len =
                let k = ref 0 in
                while !k < len do
                  let i = !frame_pos + !k in
                  if i >= old_len then begin
                    mark_diff i;
                    incr k
                  end
                  else begin
                    if
                      i < !old_buf_start
                      || i >= !old_buf_start + !old_buf_len
                    then refill_old i;
                    let take =
                      min (len - !k)
                        (!old_buf_start + !old_buf_len - i)
                    in
                    for j = 0 to take - 1 do
                      if
                        s.[off + !k + j]
                        <> Bytes.get old_buf (i - !old_buf_start + j)
                      then mark_diff (i + j)
                    done;
                    k := !k + take
                  end
                done;
                frame_pos := !frame_pos + len
              in
              scan prefix 0 4;
              emit_directory_pieces plan snapshot_end index_offsets
                (fun s off len ->
                  lane64_stream_feed lane s off len;
                  scan s off len);
              let trailer = lane64_stream_finish lane in
              scan trailer 0 8;
              assert (!frame_pos = new_len);
              if !run_start >= 0 then
                runs := (!run_start, !last_diff + 1) :: !runs;
              let runs = List.rev !runs in
              let written =
                List.fold_left
                  (fun acc (start, stop) -> acc + (stop - start))
                  0 runs
              in
              if written * 2 > new_len then write_whole ()
              else begin
                directory_skipped := new_len - written;
                (* second emission: write only the run
                   slices of each piece *)
                let pending = ref runs in
                let frame_pos = ref 0 in
                let write_piece s off len =
                  let piece_start = !frame_pos in
                  let piece_stop = piece_start + len in
                  let rec go () =
                    match !pending with
                    | (_start, stop) :: rest when stop <= piece_start ->
                        pending := rest;
                        go ()
                    | (start, stop) :: _ when start < piece_stop ->
                        let lo = max start piece_start in
                        let hi = min stop piece_stop in
                        ignore
                          (Unix.lseek fd
                             (plan.pl_dir_offset + lo) Unix.SEEK_SET);
                        write_sub s (off + (lo - piece_start))
                          (hi - lo);
                        if stop <= piece_stop then begin
                          pending := List.tl !pending;
                          go ()
                        end
                    | _ -> ()
                  in
                  go ();
                  frame_pos := piece_stop
                in
                write_piece prefix 0 4;
                emit_directory_pieces plan snapshot_end
                  index_offsets write_piece;
                write_piece trailer 0 8;
                assert (!frame_pos = new_len)
              end
          | _ -> write_whole ()
        in
        (* phase 139: on the preserving layout, first
           kernel-copy the whole snapshot range into the
           temp file: reused frames keep their offsets
           either way, so a successful copy already holds
           them (extent-shared where the filesystem
           reflinks, base inode untouched by the
           copy-on-write overwrites below) and only the
           header, directory and changed frames are
           written from userspace.  Any copy failure
           falls back to the phase-136 verbatim frame
           copy; the temp is truncated first in case a
           failed copy left a partial range behind *)
        kernel_copied :=
          preserving
          && (match reuse_ctx with
              | Some (old_fd, _, _, _, _) ->
                  kernel_copy_snapshot old_fd fd db.snapshot_len
              | None -> false);
        if preserving && not !kernel_copied then
          Unix.ftruncate fd 0;
        ignore (Unix.lseek fd 0 Unix.SEEK_SET);
        (* phase 136: copy a base frame verbatim at its old
           offset, verifying its checksum first; a corrupt
           reused frame fails with the same classified
           message materializing it raised, and the temp
           file is discarded by the handler below.
           Phase 139: after a successful kernel copy the
           frame is already in place, so only the
           verification runs.  Phase 140: that
           verification itself is skipped only under a
           matching base-file fingerprint (below); a
           corrupt reused frame otherwise still fails
           before the rename *)
        (* phase 140: with a matching fingerprint the
           kernel-copied frame is already in place and
           stat-proven identical to the frame this db
           value wrote or verified, so neither the read
           nor the checksum runs; any mismatch (or the
           frame-copy fallback, which needs the bytes)
           verifies exactly as phase 136 *)
        let skip_verify =
          !kernel_copied
          &&
          match reuse_ctx with
          | Some (_, _, _, skippable, _) -> skippable
          | None -> false
        in
        verify_skipped := skip_verify;
        (* [force_read] (phase 142) reads and verifies the
           frame even under a matching fingerprint:
           prefix segments of a table whose rebuilt index
           carries per-row checksums need those bytes,
           since a row checksum cannot be derived from
           the chunk table; [fill] carries the row spans
           whose checksums the passing chunks fill
           (phase 151: streamed, the frame is never
           materialized).  The read is charged against
           the verify-skipped share *)
        let copy_frame_gen ~force_read ~fill offset len =
          if skip_verify && not force_read then ()
          else begin
            if skip_verify then
              verify_read_bytes :=
                !verify_read_bytes + 4 + len + 8;
            let old_fd =
              match reuse_ctx with
              | Some (old_fd, _, _, _, _) -> old_fd
              | None -> assert false
            in
            (try
               match fill with
               | Some (spans, checksums) ->
                   stream_frame_checksums old_fd offset len
                     spans checksums
               | None ->
                   ignore
                     (stream_verify_frame old_fd offset len)
             with
             | Corrupt msg ->
                 raise
                   (Classified_error
                      (classified Corrupt_file
                         ("corrupt db file: " ^ msg)))
             | Unix.Unix_error (e, _, _) ->
                 raise
                   (Classified_error
                      (classified Io_error
                         ("load: " ^ Unix.error_message e))));
            old_frame_streamed :=
              !old_frame_streamed + 4 + len + 8;
            if not !kernel_copied then
              (* phase 151: the verified range re-reads
                 through the bounded buffer; a short read
                 here is the same corruption the verify
                 pass reported, write errors keep the
                 outer save classification *)
              try stream_copy_frame old_fd offset len fd offset
              with Corrupt msg ->
                raise
                  (Classified_error
                     (classified Corrupt_file
                        ("corrupt db file: " ^ msg)))
          end
        in
        let copy_frame offset len =
          copy_frame_gen ~force_read:false ~fill:None offset len
        in
        write_all fd magic_v7;
        write_all fd plan.pl_header_frame;
        (* append cursor: past the old snapshot in the
           preserving layout (reused frames keep their
           offsets, superseded frames stay as dead holes),
           right after the directory slot otherwise *)
        pos :=
          if preserving then db.snapshot_len
          else
            plan.pl_dir_offset + 4 + plan.pl_dir_len + 8
            + plan.pl_dir_slack;
        List.iter
          (fun tp ->
            Array.iteri
              (fun si (first, seg_rows, payload_len) ->
                match tp.tp_reuse with
                | Some _ ->
                    copy_frame tp.tp_seg_offsets.(si) payload_len
                | None
                  when si < Array.length tp.tp_prefix_reuse ->
                    (* phase 142: prefix segment frame stays
                       at its old offset; when the rebuilt
                       index needs per-row checksums, fill
                       them from the verified bytes (span
                       offsets were pinned by the plan's
                       length check; phase 151 fills them
                       from the streamed chunks).  Phase
                       144: a lazy append plan has no
                       prefix span arrays and needs no
                       prefix checksums unless an index
                       merge fails, so it never forces the
                       read here *)
                    let fill_checksums =
                      tp.tp_need_checksum && tp.tp_base_rows = 0
                    in
                    let fill =
                      if not fill_checksums then None
                      else
                        Some
                          ( Array.init seg_rows (fun k ->
                                let i = first + k in
                                ( tp.tp_span_offsets.(i)
                                  - tp.tp_seg_offsets.(si) - 4,
                                  tp.tp_span_lens.(i),
                                  i )),
                            tp.tp_span_checksums )
                    in
                    copy_frame_gen ~force_read:fill_checksums
                      ~fill tp.tp_seg_offsets.(si) payload_len
                | None ->
                    assert (!pos = tp.tp_seg_offsets.(si));
                    write_segment_frame tp si)
              tp.tp_segments)
          plan.pl_tables;
        assert (!pos = plan.pl_segments_end);
        (* phase 144: a lazy append plan whose index
           cannot merge materializes here -- the overlay
           and the base file are still intact, the
           appended segments are already written at their
           planned offsets -- and rebuilds canonical from
           a full plan over the same segment layout:
           prefix spans from the materialized row sizes
           (the phase 142 length pin), appended spans
           and checksums recorded while writing, prefix
           checksums read back from the verified prefix
           frames when the canonical index needs them.
           The outcome is the phase 142/143 compaction;
           only its timing moved *)
        let fallback_cache = ref None in
        let materialized_plan tp =
          match !fallback_cache with
          | Some (cached_tp, full) when cached_tp == tp -> full
          | _ ->
              (match materialize_classified tp.tp_table with
               | Ok () -> ()
               | Error e -> raise (Classified_error e));
              let t = tp.tp_table in
              let n = t.row_count in
              let rows = Array.make n [] in
              let fill = ref (n - 1) in
              List.iter
                (fun row ->
                  rows.(!fill) <- row;
                  decr fill)
                t.rows;
              let sizes = Array.make n 0 in
              let meta_totals = Array.make n 0 in
              Array.iteri
                (fun i row ->
                  let size = ref 0 in
                  let meta = ref 0 in
                  List.iter
                    (fun c ->
                      size := !size + cell_compact_size c;
                      meta := !meta + cell_meta_compact_size c)
                    row;
                  sizes.(i) <- !size;
                  meta_totals.(i) <- !meta)
                rows;
              let span_offsets = Array.make n 0 in
              let first = ref 0 in
              Array.iter
                (fun seg ->
                  let pos = ref 5 in
                  for k = 0 to seg.seg_rows - 1 do
                    let i = !first + k in
                    span_offsets.(i) <-
                      seg.seg_offset + 4 + !pos
                      + uvarint_len sizes.(i);
                    pos := !pos + uvarint_len sizes.(i) + sizes.(i)
                  done;
                  first := !first + seg.seg_rows)
                tp.tp_prefix_reuse;
              Array.iteri
                (fun k offset ->
                  span_offsets.(tp.tp_base_rows + k) <- offset)
                tp.tp_span_offsets;
              let cols =
                List.filter_map
                  (fun (_, tp', col, _) ->
                    if tp' == tp then Some col else None)
                  plan.pl_indexes
              in
              let packed_guaranteed =
                tp.tp_packed
                && Array.for_all
                     (fun i ->
                       List.for_all
                         (fun col ->
                           let key = List.nth rows.(i) col in
                           meta_totals.(i)
                           - cell_meta_compact_size key
                           + max 11 (cell_compact_size key)
                           + 15
                           <= 255)
                         cols)
                     (Array.init n (fun i -> i))
              in
              let need_checksum =
                tp.tp_indexed && not packed_guaranteed
              in
              let span_checksums =
                if not need_checksum then Bytes.empty
                else begin
                  let checksums = Bytes.create (8 * n) in
                  Bytes.blit tp.tp_span_checksums 0 checksums
                    (8 * tp.tp_base_rows)
                    (Bytes.length tp.tp_span_checksums);
                  let old_fd =
                    match reuse_ctx with
                    | Some (old_fd, _, _, _, _) -> old_fd
                    | None -> assert false
                  in
                  let first = ref 0 in
                  Array.iter
                    (fun seg ->
                      (* phase 151: streamed verify + fill,
                         the prefix segment is never read
                         whole *)
                      let spans =
                        Array.init seg.seg_rows (fun k ->
                            let i = !first + k in
                            ( span_offsets.(i) - seg.seg_offset
                              - 4,
                              sizes.(i),
                              i ))
                      in
                      (try
                         stream_frame_checksums old_fd
                           seg.seg_offset seg.seg_len spans
                           checksums
                       with
                       | Corrupt msg ->
                           raise
                             (Classified_error
                                (classified Corrupt_file
                                   ("corrupt db file: " ^ msg)))
                       | Unix.Unix_error (e, _, _) ->
                           raise
                             (Classified_error
                                (classified Io_error
                                   ("load: "
                                    ^ Unix.error_message e))));
                      old_frame_streamed :=
                        !old_frame_streamed + 4 + seg.seg_len
                        + 8;
                      first := !first + seg.seg_rows)
                    tp.tp_prefix_reuse;
                  checksums
                end
              in
              let full =
                { tp with
                  tp_rows = rows;
                  tp_sizes = sizes;
                  tp_meta_totals = meta_totals;
                  tp_span_offsets = span_offsets;
                  tp_span_lens = Array.copy sizes;
                  tp_span_checksums = span_checksums;
                  tp_need_checksum = need_checksum;
                  tp_base_rows = 0 }
              in
              fallback_cache := Some (tp, full);
              full
        in
        (* index payloads in declaration order; the cell-
           array rows of one table are shared by its
           consecutive indexes and dropped after *)
        let rows_cache = ref None in
        let index_offsets =
          List.map
            (fun (ki, tp, col, reuse_frame) ->
              match reuse_frame with
              | Some (offset, len) ->
                  copy_frame offset len;
                  index_segments := (ki, (offset, len)) :: !index_segments;
                  (offset, len)
              | None ->
              let n_cols = List.length tp.tp_table.columns in
              (* phase 143: an append-only table's index
                 merges from its old frame (directory
                 entry, since a live insert may have
                 cleared [ki_snap]) when the splice is
                 provably byte-identical to the canonical
                 rebuild; the old frame is verified first,
                 so corruption fails here instead of being
                 masked.  The read is not charged against
                 the verify-skipped share: the index frame
                 is rebuilt bytes, not reused bytes *)
              let merged =
                if tp.tp_prefix_reuse = [||] then None
                else
                  match reuse_ctx with
                  | Some (old_fd, _, _, _, index_frames) -> (
                      match
                        Hashtbl.find_opt index_frames
                          (ki.ki_table, ki.ki_column)
                      with
                      | None -> None
                      | Some (old_offset, old_len) ->
                          (* phase 157: verify streamed and
                             retain nothing; the merge reads
                             the frame piecewise from
                             [old_fd] (phase 151 collected
                             the payload here) *)
                          (try
                             ignore
                               (stream_verify_frame old_fd
                                  old_offset old_len)
                           with
                           | Corrupt msg ->
                               raise
                                 (Classified_error
                                    (classified Corrupt_file
                                       ("corrupt db file: "
                                        ^ msg)))
                           | Unix.Unix_error (e, _, _) ->
                               raise
                                 (Classified_error
                                    (classified Io_error
                                       ("load: "
                                        ^ Unix.error_message
                                            e))));
                          old_frame_streamed :=
                            !old_frame_streamed + 4 + old_len
                            + 8;
                          let base_rows =
                            Array.fold_left
                              (fun acc seg -> acc + seg.seg_rows)
                              0 tp.tp_prefix_reuse
                          in
                          prepare_merged_index ki col n_cols tp
                            old_fd old_offset old_len
                            base_rows)
                  | None -> None
              in
              let prepared =
                match merged with
                | Some (prepared, spliced, merge_old_len) ->
                    index_merged_bytes :=
                      !index_merged_bytes + spliced;
                    index_merge_old_streamed :=
                      !index_merge_old_streamed + merge_old_len;
                    prepared
                | None ->
                    (* phase 144: a lazy append plan with no
                       merge materializes and rebuilds
                       canonical; materialized plans are
                       already whole *)
                    let tp =
                      if tp.tp_base_rows = 0 then tp
                      else materialized_plan tp
                    in
                    let rows =
                      match !rows_cache with
                      | Some (cached_tp, rows) when cached_tp == tp ->
                          rows
                      | _ ->
                          let rows =
                            Array.map Array.of_list tp.tp_rows
                          in
                          rows_cache := Some (tp, rows);
                          rows
                    in
                    prepare_index_payload
                      ~packed_allowed:tp.tp_packed ki col n_cols
                      rows tp
              in
              let offset = !pos in
              write_index_frame prepared;
              index_segments :=
                (ki, (offset, prepared.pi_len))
                :: !index_segments;
              (offset, prepared.pi_len))
            plan.pl_indexes
        in
        snapshot_end := !pos;
        write_directory !snapshot_end index_offsets;
        (* phase 139: the kernel copy carried exactly the
           snapshot range (never the journal tail), and
           appended frames extended the temp to the new
           snapshot end; truncate to it before the fsync
           as a safeguard so the renamed file ends there
           exactly as the frame-copy path's does *)
        if !kernel_copied then Unix.ftruncate fd !snapshot_end;
        (* phase 141: the kernel copy also carried the
           dead frames inside the old snapshot range;
           punch holes over the dead ranges of the temp
           file now that every frame is written and
           verified -- the gaps from the new directory
           end to the old snapshot end that no reused
           frame covers.  The directory never points
           into a gap, shared extents are copy-on-write
           so the base inode is untouched, and a failed
           punch (unsupported filesystem, non-Linux)
           keeps the dead bytes exactly as phase 139.
           Gaps under 4 KiB are skipped: punching them
           would copy-on-write a shared edge block to
           reclaim nothing.  The frame-copy fallback
           and full rewrites already leave holes *)
        if !kernel_copied then begin
          let intervals =
            List.sort compare
              (List.concat_map
                 (fun tp ->
                   (* reused frames inside the old snapshot:
                      whole-table segments, or the prefix
                      segments of an append-only table
                      (phase 142) *)
                   let reused_segments =
                     match tp.tp_reuse with
                     | Some _ -> Array.length tp.tp_segments
                     | None -> Array.length tp.tp_prefix_reuse
                   in
                   List.init reused_segments (fun si ->
                       let _, _, payload_len = tp.tp_segments.(si) in
                       ( tp.tp_seg_offsets.(si),
                         tp.tp_seg_offsets.(si) + 4 + payload_len
                         + 8 )))
                 plan.pl_tables
              @ List.filter_map
                  (fun (_, _, _, reuse_frame) ->
                    match reuse_frame with
                    | Some (offset, len) ->
                        Some (offset, offset + 4 + len + 8)
                    | None -> None)
                  plan.pl_indexes)
          in
          let cursor =
            ref (plan.pl_dir_offset + 4 + plan.pl_dir_len + 8)
          in
          let punch_gap upto =
            if upto - !cursor >= 4096
               && punch_hole fd !cursor (upto - !cursor)
            then hole_punched := !hole_punched + (upto - !cursor)
          in
          List.iter
            (fun (start, stop) ->
              if start > !cursor then punch_gap start;
              if stop > !cursor then cursor := stop)
            intervals;
          if db.snapshot_len > !cursor then
            punch_gap db.snapshot_len
        end;
        Unix.fsync fd);
    Unix.rename tmp_name path;
    fsync_dir path;
    (try Unix.chmod path 0o600 with Unix.Unix_error _ -> ());
    clear_journal db;
    db.journal_base_frames <- 0;
    db.journal_base_real_frames <- 0;
    (* the file was replaced: the cached read fd and the
       snapshot mapping describe the old inode *)
    (match db.snap_fd with
     | Some (_, _, fd) ->
         (try Unix.close fd with Unix.Unix_error _ -> ());
         db.snap_fd <- None
     | None -> ());
    (* the new snapshot segments describe every table again *)
    List.iter (fun t -> t.snap_stale <- false) db.tables;
    db.base_path <- Some path;
    db.base_len <- !snapshot_end;
    db.base_ino <- stat_ino path;
    db.snapshot_len <- !snapshot_end;
    db.base_torn <- false;
    db.base_torn_bytes <- 0;
    db.base_format <- 7;
    (* phase 136: reused tables stay lazy; their segment
       offsets are unchanged, only the inode moved.  The
       parsed-segment cache spans are payload-relative
       and stay valid *)
    List.iter
      (fun tp ->
        match (tp.tp_reuse, tp.tp_table.snap) with
        | Some _, Some st ->
            tp.tp_table.snap <- Some { st with st_ino = db.base_ino }
        | _ -> ())
      plan.pl_tables;
    (* phase 144: a lazy append table that never
       materialized stays lazy over the new snapshot --
       prefix segments at their old offsets, appended
       segments where the plan wrote them, overlay
       folded in.  The parsed-segment cache carries for
       the prefix segments (payload-relative spans);
       appended segments start unparsed.  A table that
       fell back to materializing has [snap = None] and
       takes the phase 137 layout below *)
    List.iter
      (fun tp ->
        if tp.tp_base_rows > 0 then
          match tp.tp_table.snap with
          | Some st ->
              tp.tp_table.snap <-
                Some
                  { st_path = path;
                    st_ino = db.base_ino;
                    st_format = 7;
                    st_segments =
                      Array.mapi
                        (fun si (_, seg_rows, payload_len) ->
                          { seg_offset = tp.tp_seg_offsets.(si);
                            seg_len = payload_len;
                            seg_rows;
                            seg_chunks = tp.tp_chunk_tables.(si);
                            seg_chunk_bytes })
                        tp.tp_segments;
                    st_cache =
                      Array.init (Array.length tp.tp_segments)
                        (fun si ->
                          if si < Array.length st.st_cache then
                            st.st_cache.(si)
                          else None) };
              tp.tp_table.ov_inserted <- []
          | None -> ())
      plan.pl_tables;
    (* phase 137: record every table's layout in the new
       snapshot (plan offsets; chunk tables filled while
       writing, or the reused directory's) so a later
       compaction in this process can reuse unchanged
       materialized tables too.  Reused lazy tables keep
       their layout in [snap] and get none here. *)
    List.iter
      (fun tp ->
        let t = tp.tp_table in
        t.base_layout <-
          (match t.snap with
           | Some _ -> None
           | None ->
               Some
                 { st_path = path;
                   st_ino = db.base_ino;
                   st_format = 7;
                   st_segments =
                     Array.mapi
                       (fun si (_, seg_rows, payload_len) ->
                         { seg_offset = tp.tp_seg_offsets.(si);
                           seg_len = payload_len;
                           seg_rows;
                           seg_chunks = tp.tp_chunk_tables.(si);
                           seg_chunk_bytes })
                       tp.tp_segments;
                   st_cache = [||] }))
      plan.pl_tables;
    db.last_compaction <-
      Some
        { cs_reused_tables =
            List.fold_left
              (fun acc tp ->
                if tp.tp_reuse = None then acc else acc + 1)
              0 plan.pl_tables;
          cs_reused_bytes = plan.pl_reused_bytes;
          cs_rebuilt_bytes = !snapshot_end - plan.pl_reused_bytes;
          cs_dead_bytes = dead_bytes;
          cs_kernel_copied_bytes =
            (if !kernel_copied then plan.pl_reused_bytes else 0);
          cs_verify_skipped_bytes =
            (if !verify_skipped then
               plan.pl_reused_bytes - !verify_read_bytes
             else 0);
          cs_hole_punched_bytes = !hole_punched;
          cs_partial_reused_bytes = plan.pl_partial_reused_bytes;
          cs_index_merged_bytes = !index_merged_bytes;
          cs_lazy_append_tables =
            List.fold_left
              (fun acc tp ->
                if tp.tp_base_rows > 0 && tp.tp_table.snap <> None
                then acc + 1
                else acc)
              0 plan.pl_tables;
          cs_directory_skipped_bytes = !directory_skipped;
          cs_directory_streamed_bytes = !directory_streamed;
          cs_directory_old_streamed_bytes =
            directory_old_streamed;
          cs_segment_streamed_bytes = !segment_streamed;
          cs_index_streamed_bytes = !index_streamed;
          cs_old_frame_streamed_bytes = !old_frame_streamed;
          cs_index_merge_old_streamed_bytes =
            !index_merge_old_streamed
        };
    (* phase 140: every frame in the new snapshot was
       freshly built, verified while reusing, or carried
       under a matching fingerprint, so the new base
       file's fingerprint is recordable; chmod above has
       already settled its ctime *)
    record_verified_base db path;
    close_old ();
    Hashtbl.clear db.chunk_cache;
    db.last_packed_seg <- None;
    db.chunk_arena <- [];
    db.chunk_arena_used <- 0;
    db.last_chunk <- None;
    Hashtbl.clear db.seg_cache;
    db.seg_cache_bytes <- 0;
    Hashtbl.clear db.sync_hash_cache;
    db.packed_segments <-
      Array.of_list
        (List.sort
           (fun a b -> compare a.seg_offset b.seg_offset)
           (List.concat_map
              (fun tp ->
                if not tp.tp_packed then []
                else
                  Array.to_list
                    (Array.mapi
                       (fun si (_, seg_rows, payload_len) ->
                         { seg_offset = tp.tp_seg_offsets.(si);
                           seg_len = payload_len;
                           seg_rows;
                           seg_chunks = tp.tp_chunk_tables.(si);
                           seg_chunk_bytes })
                       tp.tp_segments))
              plan.pl_tables));
    (* index caches may hold row offsets into the replaced
       file; drop them, the persisted segments are current *)
    List.iter
      (fun ki ->
        ki.ki_cache <- None;
        ki.ki_sorted <- None;
        ki.ki_snap <-
          (match
             List.find_opt (fun (k, _) -> k == ki) !index_segments
           with
           | Some (_, offset) -> Some offset
           | None -> None))
      db.indexes;
    Ok ()
  with
  | Unix.Unix_error (e, _, _) ->
      unlink_tmp ();
      close_old ();
      Error (classified Io_error ("save: " ^ Unix.error_message e))
  | Short_write ->
      unlink_tmp ();
      close_old ();
      Error (classified Io_error "save: short write")
  | Classified_error e ->
      (* lazy-segment materialize failure, already
         classified corrupt/io at its source; message is
         the historical bare materialize message *)
      unlink_tmp ();
      close_old ();
      Error e
  | Corrupt msg ->
      (* encode-time bound violations on in-memory rows:
         not file corruption *)
      unlink_tmp ();
      close_old ();
      Error (classified Other_error ("save: " ^ msg))
  | Failure msg ->
      unlink_tmp ();
      close_old ();
      Error (classified Other_error msg)

(* Append journaled ops to the base file.  Caller has verified
   the file still matches the base (or is torn past it). *)
let save_append_inner db path =
  (* Phase 36: the whole save is one frame (see
     [emit_batch_payload]), so a torn append drops all
     of it.  Only a batch payload over the record bound
     falls back to one frame per op -- reachable only
     with compaction thresholds raised past the bound,
     since the default byte threshold compacts long
     before; that fallback keeps the pre-phase-36
     frame-granular semantics.  Phase 150: the plan is
     lengths only, computed analytically before the
     guard; the payload itself is streamed after the
     guard passes, so a refused append still writes
     nothing and retains the journal. *)
  let ops = List.rev db.journal in
  let frame_plan =
    match ops with
    | [] -> []
    | [ op ] -> [ (op_payload_len op, `Op op) ]
    | _ ->
        let len = batch_payload_len ops in
        if len <= max_record_bytes then [ (len, `Batch) ]
        else List.map (fun op -> (op_payload_len op, `Op op)) ops
  in
  let frame_count = List.length frame_plan in
  let streamed =
    List.fold_left (fun acc (len, _) -> acc + len) 0 frame_plan
  in
  let frames_len = streamed + (12 * frame_count) in
  try
    let fd = Unix.openfile path [ Unix.O_WRONLY ] 0o600 in
    (* Phase 82: re-verify the opened file is still the
       base this db loaded (inode + size) before writing
       at [base_len].  [appendable_base]'s stat-by-path
       check and this open are not atomic: a concurrent
       compaction renaming a fresh snapshot over [path]
       between them used to make this append land inside
       the new snapshot's segment/index region, corrupting
       its index checksum.  Checking the fd closes that
       window -- a rename after the check only orphans
       this fd, the write lands in the old inode and the
       live file stays whole.  The non-blocking lockf on
       the data file (Duck_backend locks [<path>.lock],
       never this file, so the supported path cannot
       self-conflict) likewise turns a concurrent direct
       append at the same offset -- interleaved frames,
       same corruption class -- into an explicit error
       with the journal retained for reload/retry. *)
    let guard =
      let st = Unix.fstat fd in
      if
        (match db.base_ino with
         | Some ino -> st.Unix.st_ino <> ino
         | None -> false)
        || not
             (st.Unix.st_size = db.base_len
             || (db.base_torn && st.Unix.st_size > db.base_len))
      then
        Error
          (classified Other_error
             (Printf.sprintf
                "save: base file changed under us (expected                  inode %s size %d, found inode %d size %d);                  journal retained, reload and retry"
                (match db.base_ino with
                 | Some ino -> string_of_int ino
                 | None -> "?")
                db.base_len st.Unix.st_ino st.Unix.st_size))
      else
        match
          try
            Unix.lockf fd Unix.F_TLOCK 0;
            Ok ()
          with Unix.Unix_error (e, _, _) -> Error e
        with
        | Ok () -> Ok ()
        | Error (Unix.EAGAIN | Unix.EACCES) ->
            Error
              (classified Other_error
                 "save: concurrent writer holds the base file;                   journal retained, reload and retry")
        | Error e ->
            Error
              (classified Io_error
                 ("save: lock: " ^ Unix.error_message e))
    in
    match guard with
    | Error _ as e ->
        Unix.close fd;
        e
    | Ok () ->
        Fun.protect
          ~finally:(fun () -> Unix.close fd)
          (fun () ->
            if db.base_torn then Unix.ftruncate fd db.base_len;
            ignore (Unix.lseek fd db.base_len Unix.SEEK_SET);
            (* phase 150: stream each frame -- u32be
               length, payload pieces through a bounded
               staging buffer feeding the incremental
               lane64 (text bodies at or past the staging
               size write as slices of the row strings),
               then the trailer.  Byte-identical to the
               whole-string frame build. *)
            let staging = Bytes.create 16384 in
            let scratch = Bytes.create 16 in
            List.iter
              (fun (payload_len, kind) ->
                Bytes.set_int32_be scratch 0
                  (Int32.of_int payload_len);
                write_all_bytes fd scratch 0 4;
                let lane = lane64_stream_create payload_len in
                let fill = ref 0 in
                let flush () =
                  if !fill > 0 then begin
                    lane64_stream_feed lane
                      (Bytes.unsafe_to_string staging) 0 !fill;
                    write_all_bytes fd staging 0 !fill;
                    fill := 0
                  end
                in
                let emit piece off len =
                  if len >= Bytes.length staging then begin
                    flush ();
                    lane64_stream_feed lane piece off len;
                    write_all_sub fd piece off len
                  end
                  else begin
                    if !fill + len > Bytes.length staging
                    then flush ();
                    Bytes.blit_string piece off staging !fill len;
                    fill := !fill + len
                  end
                in
                (match kind with
                 | `Op op -> emit_op_payload emit scratch op
                 | `Batch -> emit_batch_payload emit scratch ops);
                flush ();
                write_all fd (lane64_stream_finish lane))
              frame_plan;
            Unix.fsync fd);
        db.journal_base_frames <-
          db.journal_base_frames + List.length db.journal;
        db.journal_base_real_frames <-
          db.journal_base_real_frames + frame_count;
        db.last_append_streamed_bytes <- streamed;
        clear_journal db;
        db.base_len <- db.base_len + frames_len;
        db.base_torn <- false;
        db.base_torn_bytes <- 0;
        (* phase 140: our own append only extended the
           file past the verified snapshot (a torn tail
           it truncated was likewise past [base_len]), so
           refresh the fingerprint instead of voiding it;
           a db value that never verified the snapshot
           records nothing *)
        if db.verified_base <> None then
          record_verified_base db path;
        Ok ()
  with
  | Unix.Unix_error (e, _, _) ->
      Error (classified Io_error ("save: " ^ Unix.error_message e))
  | Short_write -> Error (classified Io_error "save: short write")
  | Corrupt msg -> Error (classified Other_error ("save: " ^ msg))

(* Phase 71: frame encoding above runs before the inner
   try; an encode bound violation there used to escape
   [save] as a [Corrupt] exception.  It now returns the
   same message as an [Other_error] result -- callers
   already handle save [Error]s, and in-memory rows over
   bound are not file corruption. *)
let save_append db path =
  try save_append_inner db path
  with Corrupt msg ->
    Error (classified Other_error ("save: " ^ msg))

(* Phase 35 journal auto-compaction, phase 77 deferral.
   Accumulated journal = frames/bytes already appended
   past the snapshot in the base file plus the pending
   in-memory journal (pending bytes are the journal
   accounting estimate; on-disk bytes are exact).
   Crossing a configured threshold no longer rewrites
   the snapshot inside a save that carries new ops:
   that save appends its frame like any other, so a
   bulk-update run (bear's 50-definition rebuild-all on
   defgraph large) is not blocked mid-run by a ~1s
   whole-snapshot rewrite.  The older
   journal-outgrows-snapshot rule is retired as a
   trigger: under the soft thresholds an idle save
   stays zero-write even when the journal is larger
   than a small snapshot (phase 47), and the hard bound
   below still caps replay.  Compaction then happens at
   the first of: a save with no pending ops (the idle /
   flush point, phase 35 no-op semantics), an explicit
   [compact], or the hard bound -- 4x either configured
   threshold -- which still compacts synchronously
   inside the crossing save.  Honest bound: under the
   defaults the journal therefore never exceeds
   4096 frames / 32 MiB plus the one frame that crosses
   the hard bound, and replay work after a restart is
   bounded by that, not by the soft thresholds; a caller
   that never idle-saves or compacts pays the rewrite
   once per hard-bound interval instead of once per
   soft interval.  Thresholds are per-db and not
   persisted: set them after [load] to override the
   defaults ([default_compact_max_frames] /
   [default_compact_max_bytes]).  Compaction is the same
   atomic snapshot rewrite as before and deferred frames
   are ordinary journal frames, so batch atomicity
   (phase 36) and torn-tail / complete-invalid-tail
   handling (phase 42) are unchanged; only when the
   rewrite happens changes. *)
let journal_stats db =
  ( db.journal_base_frames + List.length db.journal,
    max 0 (db.base_len - db.snapshot_len) + db.journal_bytes )

(* phase 47 real-frame total (one batch frame per save)
   plus accumulated journal bytes; the pending journal
   is one frame unless it is so large that [save_append]
   would fall back to per-op frames *)
let journal_totals db =
  let pending_frames =
    match db.journal with
    | [] -> 0
    | _ when db.journal_bytes > max_record_bytes ->
        List.length db.journal
    | _ -> 1
  in
  ( db.journal_base_real_frames + pending_frames,
    max 0 (db.base_len - db.snapshot_len) + db.journal_bytes )

let last_append_streamed_bytes db =
  db.last_append_streamed_bytes

let load_journal_streamed_bytes db =
  db.load_journal_streamed_bytes

let load_directory_streamed_bytes db =
  db.load_directory_streamed_bytes

let sync_segment_inplace_compare_bytes db =
  db.sync_segment_inplace_compare_bytes

let compaction_due db =
  let total_frames, total_bytes = journal_totals db in
  total_frames >= db.compact_max_frames
  || total_bytes >= db.compact_max_bytes

(* phase 77: true once the accumulated journal crosses
   a soft threshold and compaction is owed at the next
   idle save / explicit [compact] / hard-bound save *)
let compaction_pending db = compaction_due db

(* phase 136: reused/rebuilt/dead split of the last
   successful snapshot rewrite on this db value *)
let last_compaction_stats db = db.last_compaction

let set_journal_compaction db ~max_frames ~max_bytes =
  if max_frames < 1 || max_bytes < 1 then
    Error "journal compaction thresholds must be positive"
  else begin
    db.compact_max_frames <- max_frames;
    db.compact_max_bytes <- max_bytes;
    Ok ()
  end

let journal_compaction_thresholds db =
  (db.compact_max_frames, db.compact_max_bytes)

let appendable_base db path =
  (not db.journal_overflow) && db.base_path = Some path
  && db.base_format = 7
  &&
  match try Some (Unix.stat path) with Unix.Unix_error _ -> None with
  | Some st ->
      (match db.base_ino with
       | Some ino -> st.Unix.st_ino = ino
       | None -> true)
      && (st.Unix.st_size = db.base_len
         || (db.base_torn && st.Unix.st_size > db.base_len))
  | None -> false

let save_classified db path =
  if not (appendable_base db path) then begin
    (* Format upgrade (DUCKDB1/2 base): keep the original
       bytes as the rollback copy before the first DUCKDB3
       rewrite, mirroring the schema-migration .bak-v<old>
       rule.  An existing copy is the older original and is
       kept.  Failure leaves the original file untouched. *)
    let backup_result =
      if
        db.base_path = Some path
        && (db.base_format = 1 || db.base_format = 2
            || db.base_format = 3 || db.base_format = 4
            || db.base_format = 5 || db.base_format = 6)
        && Sys.file_exists path
      then begin
        let backup =
          path ^ ".bak-fmt" ^ string_of_int db.base_format
        in
        if Sys.file_exists backup then Ok ()
        else
          try
            let ic = open_in_bin path in
            let bytes =
              Fun.protect
                ~finally:(fun () -> close_in_noerr ic)
                (fun () -> In_channel.input_all ic)
            in
            write_atomic backup bytes
          with Sys_error msg -> Error (classified Io_error msg)
      end
      else Ok ()
    in
    match backup_result with
    | Ok () -> save_snapshot db path
    | Error e ->
        Error
          { e with
            message =
              "save: format upgrade rollback copy failed: "
              ^ e.message ^ "; original file left untouched"
          }
  end
  else begin
    let total_frames, total_bytes = journal_totals db in
    let over_soft = compaction_due db in
    (* phase 77 hard bound: 4x either configured
       threshold compacts synchronously even inside a
       save carrying ops, bounding journal growth (and
       restart replay) when no idle save ever comes *)
    let over_hard =
      total_frames >= 4 * db.compact_max_frames
      || total_bytes >= 4 * db.compact_max_bytes
    in
    if db.journal = [] && not db.base_torn && not over_soft
    then Ok ()
    else if over_hard || (db.journal = [] && over_soft)
    then save_snapshot db path
    else save_append db path
  end

(* Historical string-error save; message unchanged. *)
let save db path =
  Result.map_error classified_error_to_string
    (save_classified db path)

(* Phase 77: force the owed snapshot rewrite now -- the
   explicit end-of-batch point a bulk updater calls so
   compaction lands between runs, not inside one.  On an
   appendable base this is exactly the compaction
   [save] would run at an idle save; on any other base
   it is [save_classified], which already rewrites the
   snapshot (format upgrade keeps its rollback copy). *)
let compact_classified db path =
  if appendable_base db path then save_snapshot db path
  else save_classified db path

let compact db path =
  Result.map_error classified_error_to_string
    (compact_classified db path)

(* ---- schema migration (phase 21) ----

   [known_schema] is the current shape of every known table;
   keep it in step with the *_init functions (same order as
   Duck_backend.init_tables).  Migration reconciles a loaded
   older-version db to it by column name: missing tables are
   created empty, missing columns are filled with
   [column_default], column order is normalised to the current
   order (accessors are positional), unknown tables are kept
   untouched.  A known table carrying a column the current
   schema does not know fails the migration explicitly --
   dropping it would silently lose data; the original file is
   left untouched for manual recovery.  Steps run in version
   order, so a future version 2 adds one step here and bumps
   [current_schema_version]; each step must be idempotent
   (reconcile is: a current-shape table maps to itself). *)

let known_schema =
  [ (kv_table, kv_columns); (machine_table, machine_columns);
    (account_state_table, account_state_columns);
    (permission_table, permission_columns);
    (event_sequence_table, event_sequence_columns);
    (session_message_table, session_message_columns);
    (session_v2_table, session_v2_columns);
    (project_table, project_columns);
    (workspace_table, workspace_columns);
    (project_directory_table, project_directory_columns);
    (worktree_table, worktree_columns); (space_table, space_columns);
    (instruction_entry_table, instruction_entry_columns);
    (instruction_state_table, instruction_state_columns);
    (session_inbox_table, session_inbox_columns);
    (instruction_blob_table, instruction_blob_columns);
    (job_table, job_columns); (account_table, account_columns);
    (control_account_table, control_account_columns);
    (event_table, event_columns);
    (session_asset_table, session_asset_columns);
    (artifact_table, artifact_columns);
    (automation_table, automation_columns); (blob_table, blob_columns);
    (blob_ref_table, blob_ref_columns);
    (blob_v2_table, blob_v2_columns);
    (blob_ref_v2_table, blob_ref_v2_columns);
    (codemode_repl_blob_table, codemode_repl_blob_columns);
    (codemode_repl_blob_ref_table, codemode_repl_blob_ref_columns);
    (codemode_repl_session_table, codemode_repl_session_columns);
    (session_part_table, session_part_columns);
    (credential_table, credential_columns);
    (env_secret_table, env_secret_columns) ]

(* Default for a column an older file does not have: integer
   columns (times, counters, positions) get 0, matching the
   sqlite schema DEFAULT 0 shape; everything else NULL. *)
let column_default name =
  let int_names =
    [ "seq"; "revision"; "removed"; "wake_on_restart"; "enqueued_seq";
      "epoch_start"; "through_seq"; "token_expiry"; "active"; "created";
      "position"; "bytes"; "width"; "height"; "duration_ms"; "ordinal";
      "visible_seq"; "summary_additions"; "summary_deletions";
      "summary_files"; "tokens_input"; "tokens_output";
      "tokens_reasoning"; "tokens_cache_read"; "tokens_cache_write";
      "resume_attempts"; "run_count"; "failures"; "timeout";
      "event_position" ]
  in
  let starts prefix =
    String.length name >= String.length prefix
    && String.sub name 0 (String.length prefix) = prefix
  in
  let ends suffix =
    String.length name >= String.length suffix
    && String.sub name (String.length name - String.length suffix)
         (String.length suffix)
       = suffix
  in
  if List.mem name int_names || starts "time_" || ends "_at" then Int 0L
  else Null

let reconcile_schema db =
  let rec go = function
    | [] -> Ok ()
    | (name, columns) :: rest -> (
        match find_table db name with
        | None ->
            if List.length db.tables >= max_tables then
              Error
                (classified Other_error
                   ("migration over " ^ string_of_int max_tables
                    ^ " tables adding " ^ name))
            else begin
              db.tables <-
                db.tables @ [ make_table name columns [] 0 None ];
              go rest
            end
        | Some t ->
            let extra =
              List.filter (fun c -> not (List.mem c columns)) t.columns
            in
            if extra <> [] then
              Error
                (classified Unsupported_file
                   ("table " ^ name ^ " has unknown column(s) "
                    ^ String.concat ", " extra
                    ^ "; refusing to drop data"))
            else begin
              match materialize_classified t with
              | Error _ as e -> e
              | Ok () ->
              let index_of c =
                let rec find i = function
                  | [] -> None
                  | x :: xs -> if x = c then Some i else find (i + 1) xs
                in
                find 0 t.columns
              in
              let sources = List.map index_of columns in
              t.rows <-
                List.map
                  (fun row ->
                    List.map2
                      (fun col src ->
                        match src with
                        | Some i -> List.nth row i
                        | None -> column_default col)
                      columns sources)
                  t.rows;
              t.columns <- columns;
              t.n_columns <- List.length columns;
              t.base_layout <- None;
              go rest
            end)
  in
  go known_schema

(* One step per version bump, applied in order. *)
let migration_step db from_version =
  match from_version with
  | 0 -> reconcile_schema db
  | _ ->
      Error
        (classified Unsupported_file
           ("no migration step from schema version "
            ^ string_of_int from_version))

let schema_version db = db.schema_version

(* Migrate a just-loaded older-version db and persist it.
   Order matters for crash safety: reconcile in memory first
   (a shape error changes nothing on disk), then keep the
   original bytes at [<path>.bak-v<old>] as the rollback copy,
   then atomically rewrite [path] at the current version.
   Any failure leaves the original file byte-identical; a
   crash mid-rewrite leaves either the old file or the fully
   migrated one, never a half-migrated mix.  Rollback is
   copying the .bak-v<old> file back over [path] (older code
   reads it as before). *)
let migrate_file db path original_bytes =
  let from_version = db.schema_version in
  let rec steps v =
    if v >= current_schema_version then Ok ()
    else
      Result.bind (migration_step db v) (fun () -> steps (v + 1))
  in
  match steps from_version with
  | Error e ->
      Error
        { e with
          message =
            "schema migration v" ^ string_of_int from_version
            ^ "->v" ^ string_of_int current_schema_version
            ^ " failed: " ^ e.message
            ^ "; original file left untouched"
        }
  | Ok () -> (
      db.schema_version <- current_schema_version;
      clear_journal db;
      let backup = path ^ ".bak-v" ^ string_of_int from_version in
      match write_atomic backup original_bytes with
      | Error e ->
          Error
            { e with
              message =
                "schema migration v" ^ string_of_int from_version
                ^ "->v" ^ string_of_int current_schema_version
                ^ " failed writing rollback copy " ^ backup ^ ": "
                ^ e.message ^ "; original file left untouched"
            }
      | Ok () -> (
          match save_snapshot db path with
          | Ok () -> Ok db
          | Error e ->
              Error
                { e with
                  message =
                    "schema migration v"
                    ^ string_of_int from_version ^ "->v"
                    ^ string_of_int current_schema_version
                    ^ " failed: " ^ e.message
                    ^ "; original file left untouched, rollback \
                       copy at " ^ backup
                }))


let load_classified path =
  try
    let fd = Unix.openfile path [ Unix.O_RDONLY ] 0 in
    let file_size = (Unix.fstat fd).Unix.st_size in
    let prefix =
      if file_size = 0 then ""
      else read_exact_at fd 0 (min 8 file_size)
    in
    if
      prefix = magic_v3 || prefix = magic_v4
      || prefix = magic_v5 || prefix = magic_v6
      || prefix = magic_v7
    then begin
      let format =
        if prefix = magic_v7 then 7
        else if prefix = magic_v6 then 6
        else if prefix = magic_v5 then 5
        else if prefix = magic_v4 then 4
        else 3
      in
      let db =
        Fun.protect
          ~finally:(fun () -> Unix.close fd)
          (fun () -> deserialize_v34 format fd path file_size)
      in
      if db.schema_version < current_schema_version then begin
        (* migration keeps the original bytes as rollback copy;
           read them only on this rare path *)
        let ic = open_in_bin path in
        let data =
          Fun.protect
            ~finally:(fun () -> close_in_noerr ic)
            (fun () -> In_channel.input_all ic)
        in
        migrate_file db path data
      end
      else Ok db
    end
    else begin
      Unix.close fd;
      let ic = open_in_bin path in
      let data =
        Fun.protect
          ~finally:(fun () -> close_in_noerr ic)
          (fun () -> In_channel.input_all ic)
      in
      let loaded =
        if String.length data >= String.length magic
           && String.sub data 0 (String.length magic) = magic
        then Ok (deserialize_v2 data path)
        else if String.length data >= String.length magic_v1
                && String.sub data 0 (String.length magic_v1) = magic_v1
        then Ok (deserialize_v1 data)
        else if String.length data >= 6 && String.sub data 0 6 = "DUCKDB"
        then
          Error
            (classified Unsupported_file
               ("unsupported duck file format "
                ^ String.sub data 0 (min 8 (String.length data))
                ^ "; file left untouched"))
        else
          Error (classified Corrupt_file "corrupt db file: bad magic")
      in
      Result.bind loaded (fun db ->
          if db.schema_version < current_schema_version then
            migrate_file db path data
          else Ok db)
    end
  with
  | Corrupt msg ->
      Error (classified Corrupt_file ("corrupt db file: " ^ msg))
  | Unsupported msg -> Error (classified Unsupported_file msg)
  | Classified_error e -> Error e
  | Sys_error msg -> Error (classified Io_error ("load: " ^ msg))
  | Unix.Unix_error (e, _, _) ->
      Error (classified Io_error ("load: " ^ Unix.error_message e))

(* Historical string-error load; message unchanged. *)
let load path =
  Result.map_error classified_error_to_string (load_classified path)

(* Open [path]: load if it exists, otherwise a fresh db with the kv
   table.  A corrupt existing file is an honest error, never a
   silently emptied db.  A missing file is a fresh db, not an
   [Io_error] -- that is [load_classified]'s contract. *)
let open_file_classified path =
  if Sys.file_exists path then load_classified path
  else
    let db = open_db () in
    match kv_init db with
    | Ok () -> Ok db
    | Error msg -> Error (classified Other_error msg)

let open_file path =
  Result.map_error classified_error_to_string
    (open_file_classified path)

(* Phase 160: header + directory parse shared by the
   integrity walk and recover (the load path keeps its
   own copy in [deserialize_v34]).  Fills [db] with the
   snapshot tables / indexes and the schema version and
   returns the snapshot end offset; raises [Corrupt] /
   [Unsupported] exactly as the phase-159 inline copy
   did, so integrity messages are unchanged.  Without
   the directory no segment can be located. *)
let parse_header_directory ?(tolerate_truncation = false) db
    format fd path file_size =
  let trailer = frame_trailer_len format in
  let read_frame_seq offset =
    if offset + 4 > file_size then raise (Corrupt "truncated");
    let len = u32_of_string (read_exact_at fd offset 4) 0 in
    if len < 1 || len > max_record_bytes then
      raise (Corrupt "log record length out of range");
    if offset + 4 + len + trailer > file_size then
      raise (Corrupt "truncated");
    ( read_frame_at format fd offset len,
      offset + 4 + len + trailer )
  in
  let header, pos = read_frame_seq (String.length magic_v3) in
  if header = "" || header.[0] <> 'H' then
    raise (Corrupt "missing header record");
  let cur = { data = header; pos = 1 } in
  let version = get_u32 cur in
  if cur.pos <> String.length header then
    raise (Corrupt "trailing bytes in header");
  if version > current_schema_version then
    raise
      (Unsupported
         ("duck schema version " ^ string_of_int version
          ^ " is newer than this build supports (up to "
          ^ string_of_int current_schema_version
          ^ "); file left untouched"));
  db.schema_version <- version;
  if format >= 4 then
    parse_directory_streamed ~tolerate_truncation db format fd
      path file_size pos
  else begin
    let directory, dir_end = read_frame_seq pos in
    parse_directory_whole ~tolerate_truncation db format path
      file_size directory dir_end
  end

(* ---- Phase 159: integrity check (PRAGMA
   integrity_check analogue) ----

   [integrity_check_file] walks a .duck file without
   modifying it and reports damage instead of failing
   the whole load: header and directory frames, every
   table segment frame (checksum, row decode against
   the directory row count, and the DUCKDB6/7 chunk
   checksum table when present), every persisted
   index frame (checksum and record type), and the
   journal tail frame by frame (checksum plus replay
   into a throwaway db, so semantically impossible
   ops are reported at their frame offset).  A bad
   segment or index does not stop the walk: every
   other segment/index is still checked, so the
   report lists all located damage in one pass --
   the input a salvage/recover command needs.  The
   journal walk stops at its first bad frame (later
   ops replay against a state that no longer matches
   the file, so checking them would invent issues);
   snapshot segments/indexes are checked regardless.
   A torn journal tail keeps phase-42 semantics: not
   corruption, reported in [ir_torn_tail_bytes] with
   [ir_ok] still true.  Damage kinds reuse the
   phase-71 [error_kind] labels.  Only an unreadable
   path is an [Error] ([Io_error], same message as
   [load_classified]); a readable file always yields
   a report, including bad magic ([Corrupt_file]) and
   a future format ([Unsupported_file]).
   [ir_rows] is the logical row count after journal
   replay, or the snapshot directory count when the
   journal walk stopped on a bad frame.  Legacy
   DUCKDB1/2 files have no segment directory: they
   are decoded whole (never migrated -- the check
   must not rewrite the file) and a failure is a
   single issue at offset 0.  Index frames are
   checksum-verified whole; their block directory is
   not re-parsed, so a crafted index payload with a
   recomputed frame checksum is out of scope, exactly
   as a crafted segment payload is caught only by
   the row decode. *)

type integrity_issue = {
  ii_kind : error_kind;
  ii_offset : int; (* frame offset; 0 when unlocated *)
  ii_table : string option;
  ii_segment : int option; (* segment index in table *)
  ii_message : string;
}

type integrity_report = {
  ir_ok : bool;
  ir_format : int; (* 0 = unknown magic *)
  ir_file_bytes : int;
  ir_tables : int;
  ir_rows : int;
  ir_segments_checked : int;
  ir_indexes_checked : int;
  ir_journal_frames : int; (* frames replayed clean *)
  ir_torn_tail_bytes : int;
  ir_issues : integrity_issue list;
}

(* sqlite shape: ["ok"], or one line per issue *)
let integrity_report_to_lines report =
  if report.ir_ok then [ "ok" ]
  else
    List.map
      (fun issue ->
        Printf.sprintf "%s at offset %d%s%s: %s"
          (error_kind_to_string issue.ii_kind)
          issue.ii_offset
          (match issue.ii_table with
           | Some table -> " table " ^ table
           | None -> "")
          (match issue.ii_segment with
           | Some seg -> " segment " ^ string_of_int seg
           | None -> "")
          issue.ii_message)
      report.ir_issues

let integrity_check_file path =
  let issue kind offset table segment message =
    { ii_kind = kind; ii_offset = offset; ii_table = table;
      ii_segment = segment; ii_message = message }
  in
  let empty_report format file_bytes issues =
    { ir_ok = issues = []; ir_format = format;
      ir_file_bytes = file_bytes; ir_tables = 0; ir_rows = 0;
      ir_segments_checked = 0; ir_indexes_checked = 0;
      ir_journal_frames = 0; ir_torn_tail_bytes = 0;
      ir_issues = issues }
  in
  try
    let fd = Unix.openfile path [ Unix.O_RDONLY ] 0 in
    Fun.protect
      ~finally:(fun () -> Unix.close fd)
      (fun () ->
        let file_size = (Unix.fstat fd).Unix.st_size in
        let prefix =
          if file_size = 0 then ""
          else read_exact_at fd 0 (min 8 file_size)
        in
        let format =
          if prefix = magic_v7 then 7
          else if prefix = magic_v6 then 6
          else if prefix = magic_v5 then 5
          else if prefix = magic_v4 then 4
          else if prefix = magic_v3 then 3
          else 0
        in
        if format = 0 then begin
          (* legacy whole-file formats, bad magic, or a
             future DUCKDBn: decode without migrating *)
          let data =
            if file_size = 0 then ""
            else read_exact_at fd 0 file_size
          in
          let legacy fmt db =
            { (empty_report fmt file_size []) with
              ir_tables = List.length db.tables;
              ir_rows =
                List.fold_left
                  (fun acc t -> acc + t.row_count) 0 db.tables;
              ir_journal_frames = db.journal_base_real_frames;
              ir_torn_tail_bytes =
                (if db.base_torn then db.base_torn_bytes
                 else 0) }
          in
          try
            if prefix = magic then
              Ok (legacy 2 (deserialize_v2 data path))
            else if prefix = magic_v1 then
              Ok (legacy 1 (deserialize_v1 data))
            else if
              String.length data >= 6
              && String.sub data 0 6 = "DUCKDB"
            then
              Ok
                (empty_report 0 file_size
                   [ issue Unsupported_file 0 None None
                       ("unsupported duck file format "
                       ^ String.sub data 0
                           (min 8 (String.length data))
                       ^ "; file left untouched") ])
            else
              Ok
                (empty_report 0 file_size
                   [ issue Corrupt_file 0 None None
                       "corrupt db file: bad magic" ])
          with
          | Corrupt msg ->
              Ok
                (empty_report
                   (if prefix = magic then 2 else 1)
                   file_size
                   [ issue Corrupt_file 0 None None
                       ("corrupt db file: " ^ msg) ])
          | Unsupported msg ->
              Ok
                (empty_report
                   (if prefix = magic then 2 else 1)
                   file_size
                   [ issue Unsupported_file 0 None None msg ])
          | Classified_error e ->
              Ok
                (empty_report
                   (if prefix = magic then 2 else 1)
                   file_size
                   [ issue e.kind 0 None None e.message ])
        end
        else begin
          let trailer = frame_trailer_len format in
          let issues = ref [] in
          let add i = issues := i :: !issues in
          let db = open_db () in
          db.schema_version <- 0;
          (* header + directory: without them no segment
             can be located, so a failure here is the
             whole report *)
          let snapshot_end =
            try
              Some
                (parse_header_directory db format fd path
                   file_size)
            with
            | Corrupt msg ->
                add
                  (issue Corrupt_file
                     (String.length magic_v3) None None
                     ("corrupt db file: " ^ msg));
                None
            | Unsupported msg ->
                add
                  (issue Unsupported_file
                     (String.length magic_v3) None None msg);
                None
          in
          match snapshot_end with
          | None ->
              Ok
                (empty_report format file_size
                   (List.rev !issues))
          | Some snapshot_end ->
              db.base_path <- Some path;
              db.base_format <- format;
              let snapshot_rows =
                List.fold_left
                  (fun acc t -> acc + t.row_count) 0 db.tables
              in
              (* every segment frame: checksum + row
                 decode, then the chunk table when the
                 directory carries one *)
              let segments_checked = ref 0 in
              List.iter
                (fun t ->
                  match t.snap with
                  | None -> ()
                  | Some st ->
                      Array.iteri
                        (fun idx seg ->
                          incr segments_checked;
                          try
                            (if format >= 4 then
                               ignore
                                 (parse_segment_streamed fd
                                    seg.seg_offset seg.seg_len
                                    (List.length t.columns)
                                    seg.seg_rows)
                             else begin
                               let payload =
                                 read_frame_at format fd
                                   seg.seg_offset seg.seg_len
                               in
                               ignore
                                 (parse_segment payload
                                    (List.length t.columns)
                                    seg.seg_rows)
                             end);
                            if seg.seg_chunks <> "" then begin
                              let chunk_idx = ref 0 in
                              let lane = ref None in
                              let left = ref 0 in
                              let chunk_len idx =
                                min seg.seg_chunk_bytes
                                  (seg.seg_len
                                  - (idx * seg.seg_chunk_bytes))
                              in
                              let on_payload _pos chunk off len =
                                let off = ref off in
                                let len = ref len in
                                while !len > 0 do
                                  (match !lane with
                                   | None ->
                                       lane :=
                                         Some
                                           (lane64_stream_create
                                              (chunk_len
                                                 !chunk_idx));
                                       left :=
                                         chunk_len !chunk_idx
                                   | Some _ -> ());
                                  let take = min !left !len in
                                  lane64_stream_feed
                                    (Option.get !lane) chunk
                                    !off take;
                                  off := !off + take;
                                  len := !len - take;
                                  left := !left - take;
                                  if !left = 0 then begin
                                    let got =
                                      lane64_stream_finish
                                        (Option.get !lane)
                                    in
                                    let want =
                                      String.sub seg.seg_chunks
                                        (!chunk_idx * 8) 8
                                    in
                                    if got <> want then
                                      raise
                                        (Corrupt
                                           "segment chunk \
                                            checksum mismatch");
                                    lane := None;
                                    incr chunk_idx
                                  end
                                done
                              in
                              ignore
                                (stream_verify_frame_gen fd
                                   seg.seg_offset seg.seg_len
                                   on_payload)
                            end
                          with
                          | Corrupt msg ->
                              add
                                (issue Corrupt_file
                                   seg.seg_offset (Some t.name)
                                   (Some idx)
                                   ("corrupt db file: " ^ msg))
                          | Unix.Unix_error (e, _, _) ->
                              add
                                (issue Io_error seg.seg_offset
                                   (Some t.name) (Some idx)
                                   ("load: "
                                   ^ Unix.error_message e)))
                        st.st_segments)
                db.tables;
              (* every persisted index frame *)
              let indexes_checked = ref 0 in
              List.iter
                (fun ki ->
                  match ki.ki_snap with
                  | None -> ()
                  | Some (offset, len) ->
                      incr indexes_checked;
                      (try
                         let head =
                           if format >= 4 then
                             stream_verify_frame fd offset len
                           else
                             String.sub
                               (read_frame_at format fd offset
                                  len)
                               0 1
                         in
                         if
                           head = ""
                           || not
                                (String.contains "XYZWVPU"
                                   head.[0])
                         then
                           raise
                             (Corrupt
                                "bad index record type")
                       with
                       | Corrupt msg ->
                           add
                             (issue Corrupt_file offset
                                (Some ki.ki_table) None
                                ("corrupt db file: index "
                                ^ ki.ki_table ^ "."
                                ^ ki.ki_column ^ ": " ^ msg))
                       | Unix.Unix_error (e, _, _) ->
                           add
                             (issue Io_error offset
                                (Some ki.ki_table) None
                                ("load: "
                                ^ Unix.error_message e))))
                db.indexes;
              (* journal tail, frame by frame; stop at
                 the first bad frame, torn tail is not
                 corruption (phase 42) *)
              let journal_frames = ref 0 in
              let torn_bytes = ref 0 in
              let journal_clean = ref true in
              let pos = ref snapshot_end in
              while !journal_clean && !pos < file_size do
                if file_size - !pos < 4 then begin
                  torn_bytes := file_size - !pos;
                  pos := file_size
                end
                else begin
                  let len =
                    u32_of_string (read_exact_at fd !pos 4) 0
                  in
                  if len < 1 || len > max_record_bytes then begin
                    add
                      (issue Corrupt_file !pos None None
                         (Printf.sprintf
                            "corrupt db file: log record \
                             length out of range at journal \
                             offset %d (file size %d); tail \
                             garbage is not auto-dropped, \
                             file left untouched"
                            !pos file_size));
                    journal_clean := false
                  end
                  else if file_size - !pos < 4 + len + trailer
                  then begin
                    torn_bytes := file_size - !pos;
                    pos := file_size
                  end
                  else begin
                    let verify_error msg =
                      Printf.sprintf
                        "%s at journal offset %d (file size \
                         %d); tail garbage is not \
                         auto-dropped, file left untouched"
                        msg !pos file_size
                    in
                    (try
                       let leading =
                         if format >= 4 then
                           (read_exact_at fd (!pos + 4) 1).[0]
                         else '\000'
                       in
                       let _applied =
                         if
                           format >= 4 && len >= 5
                           && leading = 'A'
                         then
                           replay_batch_frame_streamed db fd
                             !pos len verify_error
                         else if format >= 4 && leading <> 'A'
                         then
                           replay_single_frame_streamed db fd
                             !pos len verify_error
                         else begin
                           let payload =
                             try
                               read_frame_at format fd !pos len
                             with Corrupt msg ->
                               raise
                                 (Corrupt (verify_error msg))
                           in
                           apply_op db payload
                         end
                       in
                       incr journal_frames;
                       pos := !pos + 4 + len + trailer
                     with
                     | Corrupt msg ->
                         add
                           (issue Corrupt_file !pos None None
                              ("corrupt db file: " ^ msg));
                         journal_clean := false
                     | Classified_error e ->
                         add
                           (issue e.kind !pos None None
                              e.message);
                         journal_clean := false
                     | Unix.Unix_error (e, _, _) ->
                         add
                           (issue Io_error !pos None None
                              ("load: " ^ Unix.error_message e));
                         journal_clean := false)
                  end
                end
              done;
              let issues = List.rev !issues in
              Ok
                { ir_ok = issues = [];
                  ir_format = format;
                  ir_file_bytes = file_size;
                  ir_tables = List.length db.tables;
                  ir_rows =
                    (if !journal_clean then
                       List.fold_left
                         (fun acc t -> acc + t.row_count) 0
                         db.tables
                     else snapshot_rows);
                  ir_segments_checked = !segments_checked;
                  ir_indexes_checked = !indexes_checked;
                  ir_journal_frames = !journal_frames;
                  ir_torn_tail_bytes = !torn_bytes;
                  ir_issues = issues }
        end)
  with
  | Sys_error msg -> Error (classified Io_error ("load: " ^ msg))
  | Unix.Unix_error (e, _, _) ->
      Error (classified Io_error ("load: " ^ Unix.error_message e))


(* ---- Phase 160: recover / salvage (sqlite3 .recover
   analogue) ----

   [recover_file src dst] salvages what it can from a
   .duck file into a NEW file at [dst], reporting what
   was dropped instead of failing the whole load.
   The source is only ever read (never migrated, never
   truncated, byte-identical afterwards) and [dst]
   must not exist -- recover never clobbers, so
   [src = dst] is refused by the same check.  Damage
   location reuses phase 159: [integrity_check_file]
   walks the file first, then the salvage walk parses
   the directory again and re-reads only the segments
   integrity proved good (a double walk is the honest
   cost of reusing the locator; the file is assumed
   quiescent for the duration, as with integrity).

   Semantics, sqlite .recover shaped (best effort,
   report the loss):
   - Healthy file (a torn journal tail included, phase
     42): [dst] is a streamed byte copy of the clean
     prefix, so recovery is an equivalent copy with
     nothing materialized, whatever the format.
   - Bad segment: that segment's rows drop (counted
     from the directory), every other segment of the
     table and every other table salvages.
   - Bad index frame: dropped and rebuilt from the
     salvaged rows by the snapshot rewrite; no rows
     are lost to index damage.
   - Bad journal frame: dropped whole and the walk
     continues at the next frame when the length field
     still locates it.  A frame applies atomically --
     state is checkpointed before each frame and
     restored on failure, so a batch whose delete
     targets a dropped segment row does not half-apply
     its other ops; later frames that depended on a
     dropped frame fail the same way and drop in turn.
     An implausible length cannot resync: the rest of
     the tail drops as one reported range.  A torn
     tail is not corruption (phase 42): reported in
     [rr_torn_tail_bytes], not in [rr_dropped].
   - A snapshot truncated past its directory salvages
     the segments still inside the file; segments and
     indexes beyond EOF drop as truncated and the
     journal is simply gone.
   - Bad magic, future format, corrupt legacy file, or
     a header/directory that does not parse: nothing
     can be located, so this is a classified [Error]
     and [dst] is not created.  Missing source is [Io_error];
     existing or unwritable destination is an [Error]
     and nothing is clobbered or half-written (the
     product lands by hard link from a unique temp in
     the destination directory, so a destination that
     appears mid-recover is refused, not overwritten).

   The salvaged product is a fresh DUCKDB7 snapshot at
   the source schema version (load migrates it later
   if needed; recover itself never migrates).  Foreign
   keys are not revalidated: dropping a parent segment
   can leave orphan child rows, exactly as sqlite
   .recover can -- structural integrity of the product
   is what [integrity_check_file] on [dst] proves.
   Salvaged rows are materialized in memory for the
   rewrite (the healthy copy path is not); segment
   payloads are still parsed streamed one at a time. *)

type recover_dropped = {
  rd_kind : error_kind;
  rd_offset : int; (* frame offset; 0 when unlocated *)
  rd_table : string option;
  rd_segment : int option; (* segment index in table *)
  rd_rows_dropped : int; (* known rows; 0 = unknown *)
  rd_message : string;
}

type recover_report = {
  rr_format : int;
  rr_source_bytes : int;
  rr_tables : int;
  rr_rows_recovered : int;
  rr_rows_dropped : int; (* segment rows only, known *)
  rr_segments_recovered : int;
  rr_segments_dropped : int;
  rr_indexes_dropped : int;
  rr_journal_frames_recovered : int;
  rr_journal_frames_dropped : int;
  rr_torn_tail_bytes : int;
  rr_dropped : recover_dropped list;
}

(* ["ok"] when nothing was lost, else one line per
   dropped range plus a torn-tail line when present *)
let recover_report_to_lines report =
  if report.rr_dropped = [] && report.rr_torn_tail_bytes = 0
  then [ "ok" ]
  else
    List.map
      (fun d ->
        Printf.sprintf "dropped %s at offset %d%s%s%s: %s"
          (error_kind_to_string d.rd_kind) d.rd_offset
          (match d.rd_table with
           | Some table -> " table " ^ table
           | None -> "")
          (match d.rd_segment with
           | Some seg -> " segment " ^ string_of_int seg
           | None -> "")
          (if d.rd_rows_dropped > 0 then
             " rows " ^ string_of_int d.rd_rows_dropped
           else "")
          d.rd_message)
      report.rr_dropped
    @
    (if report.rr_torn_tail_bytes > 0 then
       [ Printf.sprintf "torn tail: %d bytes dropped"
           report.rr_torn_tail_bytes ]
     else [])

let recover_file src dst =
  let exists_error () =
    classified Other_error
      ("recover: destination exists: " ^ dst
       ^ "; recover never clobbers")
  in
  (* destination must not exist (lstat: a dangling
     symlink counts, the link below would refuse it) *)
  let dst_state =
    try
      ignore (Unix.lstat dst);
      `Exists
    with
    | Unix.Unix_error (Unix.ENOENT, _, _) -> `Absent
    | Unix.Unix_error (e, _, _) ->
        `Error
          (classified Io_error
             ("recover: " ^ Unix.error_message e))
  in
  match dst_state with
  | `Exists -> Error (exists_error ())
  | `Error e -> Error e
  | `Absent -> (
      match integrity_check_file src with
      | Error e -> Error e
      | Ok report ->
          (* nothing locatable: legacy/bad-magic/future
             damage, or header/directory failure (the
             issue sits at the magic length, before any
             segment or journal frame could be) *)
          let unlocatable =
            if report.ir_issues = [] || report.ir_format >= 3
            then None
            else Some (List.hd report.ir_issues)
          in
          (match unlocatable with
           | Some issue ->
               Error (classified issue.ii_kind issue.ii_message)
           | None ->
               (* land [tmp] at [dst] without clobbering:
                  hard link refuses an existing [dst] *)
               let land_tmp tmp =
                 try
                   Unix.link tmp dst;
                   (try Unix.unlink tmp
                    with Unix.Unix_error _ -> ());
                   fsync_dir dst;
                   (try Unix.chmod dst 0o600
                    with Unix.Unix_error _ -> ());
                   Ok ()
                 with
                 | Unix.Unix_error (Unix.EEXIST, _, _) ->
                     (try Unix.unlink tmp
                      with Unix.Unix_error _ -> ());
                     Error (exists_error ())
                 | Unix.Unix_error (e, _, _) ->
                     (try Unix.unlink tmp
                      with Unix.Unix_error _ -> ());
                     Error
                       (classified Io_error
                          ("recover: " ^ Unix.error_message e))
               in
               if report.ir_issues = [] then begin
                 (* healthy (torn tail included): streamed
                    byte copy of the clean prefix *)
                 let clean_len =
                   report.ir_file_bytes
                   - report.ir_torn_tail_bytes
                 in
                 let copied =
                   let tmp = ref None in
                   let unlink_tmp () =
                     match !tmp with
                     | Some t ->
                         (try Unix.unlink t
                          with Unix.Unix_error _ -> ())
                     | None -> ()
                   in
                   try
                     let tmp_name, out_fd = open_unique_tmp dst in
                     tmp := Some tmp_name;
                     Fun.protect
                       ~finally:(fun () -> Unix.close out_fd)
                       (fun () ->
                         let in_fd =
                           Unix.openfile src [ Unix.O_RDONLY ] 0
                         in
                         Fun.protect
                           ~finally:(fun () -> Unix.close in_fd)
                           (fun () ->
                             let buf = Bytes.create 65536 in
                             let left = ref clean_len in
                             while !left > 0 do
                               let n =
                                 Unix.read in_fd buf 0
                                   (min (Bytes.length buf) !left)
                               in
                               if n = 0 then
                                 raise (Corrupt "truncated");
                               write_all_bytes out_fd buf 0 n;
                               left := !left - n
                             done;
                             Unix.fsync out_fd));
                     land_tmp tmp_name
                   with
                   | Unix.Unix_error (e, _, _) ->
                       unlink_tmp ();
                       Error
                         (classified Io_error
                            ("recover: "
                            ^ Unix.error_message e))
                   | Short_write ->
                       unlink_tmp ();
                       Error
                         (classified Io_error
                            "recover: short write")
                   | Corrupt msg ->
                       unlink_tmp ();
                       Error
                         (classified Corrupt_file
                            ("corrupt db file: " ^ msg))
                 in
                 Result.map
                   (fun () ->
                     { rr_format = report.ir_format;
                       rr_source_bytes = report.ir_file_bytes;
                       rr_tables = report.ir_tables;
                       rr_rows_recovered = report.ir_rows;
                       rr_rows_dropped = 0;
                       rr_segments_recovered =
                         report.ir_segments_checked;
                       rr_segments_dropped = 0;
                       rr_indexes_dropped = 0;
                       rr_journal_frames_recovered =
                         report.ir_journal_frames;
                       rr_journal_frames_dropped = 0;
                       rr_torn_tail_bytes =
                         report.ir_torn_tail_bytes;
                       rr_dropped = [] })
                   copied
               end
               else begin
                 (* damaged DUCKDB3+: salvage walk *)
                 let format = report.ir_format in
                 let file_size = report.ir_file_bytes in
                 let trailer = frame_trailer_len format in
                 let bad_segments =
                   List.filter_map
                     (fun i ->
                       match (i.ii_table, i.ii_segment) with
                       | Some table, Some seg ->
                           Some ((table, seg), i)
                       | _ -> None)
                     report.ir_issues
                 in
                 let bad_index_offsets =
                   List.filter_map
                     (fun i ->
                       match (i.ii_table, i.ii_segment) with
                       | Some _, None -> Some i.ii_offset
                       | _ -> None)
                     report.ir_issues
                 in
                 let dropped = ref [] in
                 let drop d = dropped := d :: !dropped in
                 let segments_recovered = ref 0 in
                 let segments_dropped = ref 0 in
                 let rows_dropped = ref 0 in
                 let indexes_dropped = ref 0 in
                 let journal_recovered = ref 0 in
                 let journal_dropped = ref 0 in
                 let torn_bytes = ref 0 in
                 let salvage () =
                   let fd = Unix.openfile src [ Unix.O_RDONLY ] 0 in
                   Fun.protect
                     ~finally:(fun () -> Unix.close fd)
                     (fun () ->
                       let db = open_db () in
                       db.schema_version <- 0;
                       (* tolerate a snapshot truncated
                          past the directory: segments /
                          indexes beyond EOF drop below,
                          the journal is simply gone *)
                       let snapshot_end =
                         parse_header_directory
                           ~tolerate_truncation:true db format
                           fd src file_size
                       in
                       db.base_path <- Some src;
                       db.base_format <- format;
                       (* segments: keep the good, drop the
                          located-bad (or newly failing) *)
                       List.iter
                         (fun t ->
                           match t.snap with
                           | None -> ()
                           | Some st ->
                               let salvaged = ref [] in
                               Array.iteri
                                 (fun idx seg ->
                                   let located_bad =
                                     List.assoc_opt (t.name, idx)
                                       bad_segments
                                   in
                                   let drop_segment kind message =
                                     incr segments_dropped;
                                     rows_dropped :=
                                       !rows_dropped + seg.seg_rows;
                                     drop
                                       { rd_kind = kind;
                                         rd_offset = seg.seg_offset;
                                         rd_table = Some t.name;
                                         rd_segment = Some idx;
                                         rd_rows_dropped =
                                           seg.seg_rows;
                                         rd_message = message }
                                   in
                                   match located_bad with
                                   | Some issue ->
                                       drop_segment issue.ii_kind
                                         issue.ii_message
                                   | None -> (
                                       try
                                         let rows, _spans =
                                           if format >= 4 then
                                             parse_segment_streamed
                                               fd seg.seg_offset
                                               seg.seg_len
                                               (List.length
                                                  t.columns)
                                               seg.seg_rows
                                           else
                                             parse_segment
                                               (read_frame_at format
                                                  fd seg.seg_offset
                                                  seg.seg_len)
                                               (List.length
                                                  t.columns)
                                               seg.seg_rows
                                         in
                                         incr segments_recovered;
                                         salvaged :=
                                           rows :: !salvaged
                                       with
                                       | Corrupt msg ->
                                           drop_segment Corrupt_file
                                             ("corrupt db file: "
                                              ^ msg)
                                       | Classified_error e ->
                                           drop_segment e.kind
                                             e.message
                                       | Unix.Unix_error (e, _, _) ->
                                           drop_segment Io_error
                                             ("load: "
                                              ^ Unix.error_message
                                                  e)))
                                 st.st_segments;
                               let rows =
                                 List.concat (List.rev !salvaged)
                               in
                               t.rows <- List.rev rows;
                               t.row_count <- List.length rows;
                               t.snap <- None;
                               Hashtbl.clear t.ov_replaced;
                               t.ov_inserted <- [];
                               t.base_layout <- None;
                               t.snap_stale <- true)
                         db.tables;
                       (* indexes: declarations survive, the
                          persisted frames do not -- the
                          snapshot rewrite rebuilds them *)
                       List.iter
                         (fun ki ->
                           (match ki.ki_snap with
                            | Some (offset, len)
                              when offset + 4 + len + trailer
                                   > file_size
                                   && not
                                        (List.mem offset
                                           bad_index_offsets) ->
                                incr indexes_dropped;
                                drop
                                  { rd_kind = Corrupt_file;
                                    rd_offset = offset;
                                    rd_table = Some ki.ki_table;
                                    rd_segment = None;
                                    rd_rows_dropped = 0;
                                    rd_message =
                                      "corrupt db file:                                        truncated; index rebuilt                                        from salvaged rows" }
                            | Some (offset, _len)
                              when List.mem offset
                                     bad_index_offsets ->
                                incr indexes_dropped;
                                let issue =
                                  List.find
                                    (fun i ->
                                      i.ii_offset = offset
                                      && i.ii_table <> None
                                      && i.ii_segment = None)
                                    report.ir_issues
                                in
                                drop
                                  { rd_kind = issue.ii_kind;
                                    rd_offset = offset;
                                    rd_table = Some ki.ki_table;
                                    rd_segment = None;
                                    rd_rows_dropped = 0;
                                    rd_message =
                                      issue.ii_message
                                      ^ "; index rebuilt from \
                                         salvaged rows" }
                            | _ -> ());
                           ki.ki_snap <- None;
                           ki.ki_cache <- None;
                           ki.ki_sorted <- None)
                         db.indexes;
                       (* journal: frame by frame, each frame
                          atomic via checkpoint/restore *)
                       let checkpoint () =
                         ( db.tables,
                           List.map
                             (fun t ->
                               ( t, t.columns, t.n_columns,
                                 t.rows, t.row_count, t.snap,
                                 t.ov_inserted,
                                 Hashtbl.copy t.ov_replaced,
                                 t.snap_stale, t.base_layout ))
                             db.tables,
                           db.indexes )
                       in
                       let restore (tables, saved, indexes) =
                         db.tables <- tables;
                         List.iter
                           (fun ( t, columns, n_columns, rows,
                                  row_count, snap, ov_inserted,
                                  ov_replaced, snap_stale,
                                  base_layout ) ->
                             t.columns <- columns;
                             t.n_columns <- n_columns;
                             t.rows <- rows;
                             t.row_count <- row_count;
                             t.snap <- snap;
                             t.ov_inserted <- ov_inserted;
                             Hashtbl.clear t.ov_replaced;
                             Hashtbl.iter
                               (Hashtbl.replace t.ov_replaced)
                               ov_replaced;
                             t.snap_stale <- snap_stale;
                             t.base_layout <- base_layout)
                           saved;
                         db.indexes <- indexes;
                         (* index caches are rebuildable and
                            may have been mutated in place *)
                         List.iter
                           (fun ki ->
                             ki.ki_snap <- None;
                             ki.ki_cache <- None;
                             ki.ki_sorted <- None)
                           db.indexes
                       in
                       let pos = ref snapshot_end in
                       let stop = ref false in
                       while (not !stop) && !pos < file_size do
                         if file_size - !pos < 4 then begin
                           torn_bytes := file_size - !pos;
                           pos := file_size
                         end
                         else begin
                           let len =
                             u32_of_string
                               (read_exact_at fd !pos 4) 0
                           in
                           if len < 1 || len > max_record_bytes
                           then begin
                             (* cannot resync: the whole
                                remaining tail drops *)
                             incr journal_dropped;
                             drop
                               { rd_kind = Corrupt_file;
                                 rd_offset = !pos;
                                 rd_table = None;
                                 rd_segment = None;
                                 rd_rows_dropped = 0;
                                 rd_message =
                                   Printf.sprintf
                                     "corrupt db file: log \
                                      record length out of \
                                      range at journal offset \
                                      %d (file size %d); \
                                      remaining %d tail bytes \
                                      dropped, cannot resync"
                                     !pos file_size
                                     (file_size - !pos) };
                             stop := true
                           end
                           else if
                             file_size - !pos < 4 + len + trailer
                           then begin
                             torn_bytes := file_size - !pos;
                             pos := file_size
                           end
                           else begin
                             let frame_offset = !pos in
                             let verify_error msg =
                               Printf.sprintf
                                 "%s at journal offset %d \
                                  (file size %d)"
                                 msg frame_offset file_size
                             in
                             let saved = checkpoint () in
                             (try
                                let leading =
                                  if format >= 4 then
                                    (read_exact_at fd
                                       (frame_offset + 4) 1).[0]
                                  else '\000'
                                in
                                ignore
                                  (if
                                     format >= 4 && len >= 5
                                     && leading = 'A'
                                   then
                                     replay_batch_frame_streamed
                                       db fd frame_offset len
                                       verify_error
                                   else if
                                     format >= 4 && leading <> 'A'
                                   then
                                     replay_single_frame_streamed
                                       db fd frame_offset len
                                       verify_error
                                   else begin
                                     let payload =
                                       try
                                         read_frame_at format fd
                                           frame_offset len
                                       with Corrupt msg ->
                                         raise
                                           (Corrupt
                                              (verify_error msg))
                                     in
                                     apply_op db payload
                                   end);
                                incr journal_recovered
                              with
                              | Corrupt msg ->
                                  restore saved;
                                  incr journal_dropped;
                                  drop
                                    { rd_kind = Corrupt_file;
                                      rd_offset = frame_offset;
                                      rd_table = None;
                                      rd_segment = None;
                                      rd_rows_dropped = 0;
                                      rd_message =
                                        "corrupt db file: " ^ msg }
                              | Classified_error e ->
                                  restore saved;
                                  incr journal_dropped;
                                  drop
                                    { rd_kind = e.kind;
                                      rd_offset = frame_offset;
                                      rd_table = None;
                                      rd_segment = None;
                                      rd_rows_dropped = 0;
                                      rd_message = e.message }
                              | Unix.Unix_error (e, _, _) ->
                                  restore saved;
                                  incr journal_dropped;
                                  drop
                                    { rd_kind = Io_error;
                                      rd_offset = frame_offset;
                                      rd_table = None;
                                      rd_segment = None;
                                      rd_rows_dropped = 0;
                                      rd_message =
                                        "load: "
                                        ^ Unix.error_message e });
                             pos := frame_offset + 4 + len + trailer
                           end
                         end
                       done;
                       db)
                 in
                 let written =
                   try
                     let db = salvage () in
                     (* detach from the source before the
                        rewrite: no frame reuse, no append,
                        indexes rebuilt from live rows *)
                     clear_journal db;
                     db.journal_base_frames <- 0;
                     db.journal_base_real_frames <- 0;
                     db.base_path <- None;
                     db.base_len <- 0;
                     db.base_ino <- None;
                     db.snapshot_len <- 0;
                     db.base_torn <- false;
                     db.base_torn_bytes <- 0;
                     db.base_format <- 0;
                     db.sm_index <- None;
                     db.packed_segments <- [||];
                     db.verified_base <- None;
                     drop_snap_fd db;
                     Hashtbl.clear db.chunk_cache;
                     Hashtbl.clear db.seg_cache;
                     db.seg_cache_bytes <- 0;
                     List.iter
                       (fun ki ->
                         ki.ki_snap <- None;
                         ki.ki_cache <- None;
                         ki.ki_sorted <- None)
                       db.indexes;
                     let rows_recovered =
                       List.fold_left
                         (fun acc t -> acc + t.row_count) 0
                         db.tables
                     in
                     let tables = List.length db.tables in
                     (* snapshot to a unique temp, then land
                        it without clobbering *)
                     let tmp_name, tmp_fd = open_unique_tmp dst in
                     Unix.close tmp_fd;
                     Unix.unlink tmp_name;
                     (match save_snapshot db tmp_name with
                      | Error e ->
                          (try Unix.unlink tmp_name
                           with Unix.Unix_error _ -> ());
                          Error e
                      | Ok () ->
                          Result.map
                            (fun () -> (tables, rows_recovered))
                            (land_tmp tmp_name))
                   with
                   | Corrupt msg ->
                       Error
                         (classified Corrupt_file
                            ("corrupt db file: " ^ msg))
                   | Unsupported msg ->
                       Error (classified Unsupported_file msg)
                   | Classified_error e -> Error e
                   | Unix.Unix_error (e, _, _) ->
                       Error
                         (classified Io_error
                            ("recover: " ^ Unix.error_message e))
                   | Sys_error msg ->
                       Error
                         (classified Io_error ("recover: " ^ msg))
                 in
                 Result.map
                   (fun (tables, rows_recovered) ->
                     { rr_format = format;
                       rr_source_bytes = file_size;
                       rr_tables = tables;
                       rr_rows_recovered = rows_recovered;
                       rr_rows_dropped = !rows_dropped;
                       rr_segments_recovered =
                         !segments_recovered;
                       rr_segments_dropped = !segments_dropped;
                       rr_indexes_dropped = !indexes_dropped;
                       rr_journal_frames_recovered =
                         !journal_recovered;
                       rr_journal_frames_dropped =
                         !journal_dropped;
                       rr_torn_tail_bytes = !torn_bytes;
                       rr_dropped = List.rev !dropped })
                   written
               end))


(* ---- Phase 161: dump / import (sqlite3 .dump / .read
   analogue) ----

   [dump_db db] / [dump_file path] export every table
   as SQL-flavoured text in the sqlite .dump shape:

     PRAGMA foreign_keys=OFF;
     PRAGMA user_version=<schema version>;
     BEGIN TRANSACTION;
     CREATE TABLE "t" ("a","b");
     INSERT INTO "t" VALUES (...);
     CREATE INDEX "idx_t_a" ON "t"("a");
     COMMIT;

   Tables and rows are in creation / insertion order,
   declared key indexes last (sqlite order).  Duck
   columns carry no declared type, so CREATE TABLE
   lists bare quoted names (sqlite accepts typeless
   columns).  Cells keep their type: NULL, int64
   decimal, text single-quoted with quotes doubled --
   except a text cell carrying control bytes (below
   0x20 other than tab / newline, or 0x7f, CR
   included) is written whole as an X'hex' blob
   literal and restored as text on import, so the
   dump itself never contains raw control bytes from
   cell data.  Newline and tab stay literal inside
   the quoted string, as sqlite quote() leaves them.
   High bytes (>= 0x80) stay literal: cell bytes are
   preserved exactly, valid UTF-8 or not.
   Identifiers are double-quoted with quotes doubled;
   an identifier carrying control bytes is an honest
   [Other_error] instead of a dump no reader could
   trust.  A zero-column table dumps as
   CREATE TABLE "t" (); with INSERT ... VALUES ();
   rows -- a duck shape sqlite has no equivalent for,
   round-tripped here and documented as the bound.

   [dump_file] loads without migrating (the load
   dispatch minus [migrate_file]): the source is only
   read, byte-identical afterwards whatever its
   format or schema version, and the dump carries
   that version in PRAGMA user_version.  A torn
   journal tail dumps the clean prefix (phase 42);
   corruption is the classified load error, never a
   partial dump.  The whole dump is one string in
   memory (tables materialize to dump them); a
   streaming writer is future CLI work, not claimed.

   [import_dump text] parses exactly this shape (plus
   the tolerant hand-written variants: lowercase
   keywords, -- comments, multi-row VALUES, an
   optional INSERT column list mapped by name with
   omitted columns NULL, CREATE TABLE / INDEX
   IF NOT EXISTS, bare statements without the
   transaction wrapper).  Anything else -- unknown
   statement, unknown PRAGMA, typed column
   definitions, INSERT OR ..., real literals,
   duplicate table, INSERT into an unknown table,
   column-count mismatch, bad / odd hex, unterminated
   string, BEGIN without COMMIT, empty dump -- is a
   classified [Other_error] naming the line, and no
   partial db is returned: the db is built fresh and
   discarded whole on any error, so a bad dump never
   invents rows.  A user_version above
   [current_schema_version] is [Unsupported_file];
   absent user_version means the current version.
   Inserts run with FK suspended (the dump's
   foreign_keys=OFF contract: creation order may put
   a child before its parent); row / cell / table /
   column bounds are the usual classified checks.
   Indexes apply after the statements, in dump order.
   dump -> import -> dump is byte-identical.

   [import_dump_file dump_path dst] additionally
   lands the imported db as a fresh DUCKDB7 snapshot
   at [dst], which must not exist (recover's rule:
   never clobber, product lands by hard link from a
   unique temp); a bad dump creates nothing. *)

type dump_report = {
  dr_tables : int;
  dr_rows : int;
  dr_indexes : int;
  dr_bytes : int; (* dump text length *)
  dr_schema_version : int;
}

type import_report = {
  im_tables : int;
  im_rows : int;
  im_indexes : int;
  im_schema_version : int;
}

let dump_bad message =
  raise (Classified_error (classified Other_error message))

let dump_quote_ident s =
  String.iter
    (fun ch ->
      let c = Char.code ch in
      if c < 0x20 || c = 0x7f then
        dump_bad
          ("dump: identifier contains control bytes: "
          ^ String.escaped s))
    s;
  "\""
  ^ String.concat "\"\"" (String.split_on_char '"' s)
  ^ "\""

let dump_text_needs_hex s =
  let rec go i =
    if i >= String.length s then false
    else
      let c = Char.code s.[i] in
      if (c < 0x20 && c <> 0x09 && c <> 0x0a) || c = 0x7f
      then true
      else go (i + 1)
  in
  go 0

let dump_cell_sql = function
  | Null -> "NULL"
  | Int i -> Int64.to_string i
  | Text s ->
      if dump_text_needs_hex s then begin
        let buf = Buffer.create (2 * String.length s + 3) in
        Buffer.add_string buf "X'";
        String.iter
          (fun ch -> Printf.bprintf buf "%02x" (Char.code ch))
          s;
        Buffer.add_char buf '\'';
        Buffer.contents buf
      end
      else
        "'" ^ String.concat "''" (String.split_on_char '\'' s)
        ^ "'"

let dump_db db =
  try
    let buf = Buffer.create 4096 in
    Buffer.add_string buf "PRAGMA foreign_keys=OFF;\n";
    Printf.bprintf buf "PRAGMA user_version=%d;\n"
      db.schema_version;
    Buffer.add_string buf "BEGIN TRANSACTION;\n";
    let rows_total = ref 0 in
    List.iter
      (fun t ->
        (match materialize_classified t with
         | Ok () -> ()
         | Error e -> raise (Classified_error e));
        Printf.bprintf buf "CREATE TABLE %s (%s);\n"
          (dump_quote_ident t.name)
          (String.concat ","
             (List.map dump_quote_ident t.columns));
        List.iter
          (fun row ->
            if List.length row <> List.length t.columns then
              dump_bad
                ("dump: row width mismatch in table " ^ t.name);
            incr rows_total;
            Printf.bprintf buf "INSERT INTO %s VALUES (%s);\n"
              (dump_quote_ident t.name)
              (String.concat ","
                 (List.map dump_cell_sql row)))
          (List.rev t.rows))
      db.tables;
    List.iter
      (fun ki ->
        (match find_table db ki.ki_table with
         | Some t
           when column_index t.columns ki.ki_column <> None ->
             ()
         | _ ->
             dump_bad
               ("dump: declared index on unknown column: "
               ^ ki.ki_table ^ "." ^ ki.ki_column));
        Printf.bprintf buf "CREATE INDEX %s ON %s(%s);\n"
          (dump_quote_ident
             ("idx_" ^ ki.ki_table ^ "_" ^ ki.ki_column))
          (dump_quote_ident ki.ki_table)
          (dump_quote_ident ki.ki_column))
      db.indexes;
    Buffer.add_string buf "COMMIT;\n";
    let text = Buffer.contents buf in
    Ok
      ( text,
        { dr_tables = List.length db.tables;
          dr_rows = !rows_total;
          dr_indexes = List.length db.indexes;
          dr_bytes = String.length text;
          dr_schema_version = db.schema_version } )
  with Classified_error e -> Error e

(* [load_classified] minus migration: dump must never
   rewrite its source, so an older schema version is
   dumped as-is (user_version carries it) instead of
   being reconciled and persisted first. *)
let load_no_migrate path =
  try
    let fd = Unix.openfile path [ Unix.O_RDONLY ] 0 in
    let file_size = (Unix.fstat fd).Unix.st_size in
    let prefix =
      if file_size = 0 then ""
      else read_exact_at fd 0 (min 8 file_size)
    in
    if
      prefix = magic_v3 || prefix = magic_v4
      || prefix = magic_v5 || prefix = magic_v6
      || prefix = magic_v7
    then begin
      let format =
        if prefix = magic_v7 then 7
        else if prefix = magic_v6 then 6
        else if prefix = magic_v5 then 5
        else if prefix = magic_v4 then 4
        else 3
      in
      Ok
        (Fun.protect
           ~finally:(fun () -> Unix.close fd)
           (fun () -> deserialize_v34 format fd path file_size))
    end
    else begin
      Unix.close fd;
      let ic = open_in_bin path in
      let data =
        Fun.protect
          ~finally:(fun () -> close_in_noerr ic)
          (fun () -> In_channel.input_all ic)
      in
      if
        String.length data >= String.length magic
        && String.sub data 0 (String.length magic) = magic
      then Ok (deserialize_v2 data path)
      else if
        String.length data >= String.length magic_v1
        && String.sub data 0 (String.length magic_v1)
             = magic_v1
      then Ok (deserialize_v1 data)
      else if String.length data >= 6 && String.sub data 0 6 = "DUCKDB"
      then
        Error
          (classified Unsupported_file
             ("unsupported duck file format "
             ^ String.sub data 0 (min 8 (String.length data))
             ^ "; file left untouched"))
      else
        Error (classified Corrupt_file "corrupt db file: bad magic")
    end
  with
  | Corrupt msg ->
      Error (classified Corrupt_file ("corrupt db file: " ^ msg))
  | Unsupported msg -> Error (classified Unsupported_file msg)
  | Classified_error e -> Error e
  | Sys_error msg -> Error (classified Io_error ("load: " ^ msg))
  | Unix.Unix_error (e, _, _) ->
      Error (classified Io_error ("load: " ^ Unix.error_message e))

let dump_file path =
  Result.bind (load_no_migrate path) dump_db

(* --- dump parser (import) --- *)

type dump_token =
  | Dt_ident of string
  | Dt_string of string
  | Dt_blob of string (* X'hex' decoded, restored as text *)
  | Dt_int of int64
  | Dt_word of string
  | Dt_punct of char

exception Bad_dump of string

let bad_dump line message =
  raise
    (Bad_dump
       (Printf.sprintf "dump parse at line %d: %s" line message))

let tokenize_dump s =
  let n = String.length s in
  let toks = ref [] in
  let i = ref 0 in
  let line = ref 1 in
  let push t = toks := (t, !line) :: !toks in
  let hex_value line ch =
    if ch >= '0' && ch <= '9' then Char.code ch - Char.code '0'
    else if ch >= 'a' && ch <= 'f' then
      Char.code ch - Char.code 'a' + 10
    else if ch >= 'A' && ch <= 'F' then
      Char.code ch - Char.code 'A' + 10
    else bad_dump line "bad hex blob"
  in
  while !i < n do
    let c = s.[!i] in
    if c = '\n' then begin
      incr line;
      incr i
    end
    else if c = ' ' || c = '\t' || c = '\r' then incr i
    else if c = '-' && !i + 1 < n && s.[!i + 1] = '-' then begin
      while !i < n && s.[!i] <> '\n' do
        incr i
      done
    end
    else if c = '"' then begin
      let start_line = !line in
      incr i;
      let buf = Buffer.create 16 in
      let rec go () =
        if !i >= n then
          bad_dump start_line "unterminated quoted identifier";
        if s.[!i] = '"' then begin
          if !i + 1 < n && s.[!i + 1] = '"' then begin
            Buffer.add_char buf '"';
            i := !i + 2;
            go ()
          end
          else incr i
        end
        else begin
          if s.[!i] = '\n' then incr line;
          Buffer.add_char buf s.[!i];
          incr i;
          go ()
        end
      in
      go ();
      push (Dt_ident (Buffer.contents buf))
    end
    else if
      c = '\''
      || ((c = 'X' || c = 'x') && !i + 1 < n && s.[!i + 1] = '\'')
    then begin
      let start_line = !line in
      let blob = c = 'X' || c = 'x' in
      i := !i + if blob then 2 else 1;
      let buf = Buffer.create 64 in
      let rec go () =
        if !i >= n then
          bad_dump start_line "unterminated string literal";
        if s.[!i] = '\'' then begin
          if (not blob) && !i + 1 < n && s.[!i + 1] = '\''
          then begin
            Buffer.add_char buf '\'';
            i := !i + 2;
            go ()
          end
          else incr i
        end
        else begin
          if s.[!i] = '\n' then incr line;
          Buffer.add_char buf s.[!i];
          incr i;
          go ()
        end
      in
      go ();
      let raw = Buffer.contents buf in
      if blob then begin
        if String.length raw mod 2 <> 0 then
          bad_dump start_line "odd hex blob";
        let bytes = Bytes.create (String.length raw / 2) in
        for k = 0 to Bytes.length bytes - 1 do
          Bytes.set bytes k
            (Char.chr
               ((hex_value start_line raw.[2 * k] lsl 4)
               lor hex_value start_line raw.[(2 * k) + 1]))
        done;
        push (Dt_blob (Bytes.to_string bytes))
      end
      else push (Dt_string raw)
    end
    else if
      c = '(' || c = ')' || c = ',' || c = ';' || c = '='
    then begin
      push (Dt_punct c);
      incr i
    end
    else if
      (c >= '0' && c <= '9')
      || (c = '-' && !i + 1 < n && s.[!i + 1] >= '0'
          && s.[!i + 1] <= '9')
    then begin
      let start = !i in
      if c = '-' then incr i;
      while !i < n && s.[!i] >= '0' && s.[!i] <= '9' do
        incr i
      done;
      match
        Int64.of_string_opt (String.sub s start (!i - start))
      with
      | Some v -> push (Dt_int v)
      | None -> bad_dump !line "bad integer literal"
    end
    else begin
      let start = !i in
      while
        !i < n
        && (let ch = s.[!i] in
            (ch >= 'a' && ch <= 'z')
            || (ch >= 'A' && ch <= 'Z')
            || (ch >= '0' && ch <= '9') || ch = '_')
      do
        incr i
      done;
      if !i = start then
        bad_dump !line
          (Printf.sprintf "unexpected character %c" c);
      push (Dt_word (String.sub s start (!i - start)))
    end
  done;
  List.rev !toks

let import_dump text =
  let db = open_db () in
  try
    let toks = Array.of_list (tokenize_dump text) in
    let pos = ref 0 in
    let peek () =
      if !pos < Array.length toks then Some toks.(!pos)
      else None
    in
    let last_line () =
      if Array.length toks = 0 then 1
      else snd toks.(Array.length toks - 1)
    in
    let next () =
      match peek () with
      | Some t ->
          incr pos;
          t
      | None -> bad_dump (last_line ()) "unexpected end of dump"
    in
    let expect_punct c =
      match next () with
      | Dt_punct c', _ when c' = c -> ()
      | _, line ->
          bad_dump line (Printf.sprintf "expected '%c'" c)
    in
    let expect_word w =
      match next () with
      | Dt_word w', _ when String.uppercase_ascii w' = w -> ()
      | _, line -> bad_dump line ("expected " ^ w)
    in
    let accept_word w =
      match peek () with
      | Some (Dt_word w', _) when String.uppercase_ascii w' = w
        ->
          incr pos;
          true
      | _ -> false
    in
    let ident () =
      match next () with
      | Dt_ident s, _ -> s
      | Dt_word s, _ -> s
      | _, line -> bad_dump line "expected identifier"
    in
    let or_bad line = function
      | Ok () -> ()
      | Error e ->
          bad_dump line e.message
    in
    let schema_version = ref None in
    let indexes = ref [] in
    let rows_total = ref 0 in
    let in_txn = ref false in
    let saw_statement = ref false in
    let rec statements () =
      match peek () with
      | None -> ()
      | Some (Dt_word w, line) -> (
          saw_statement := true;
          match String.uppercase_ascii w with
          | "PRAGMA" -> begin
              ignore (next ());
              let name = ident () in
              expect_punct '=';
              (match String.lowercase_ascii name with
               | "foreign_keys" -> (
                   match next () with
                   | Dt_word v, _
                     when List.mem (String.uppercase_ascii v)
                            [ "OFF"; "ON" ] ->
                       ()
                   | Dt_int (0L | 1L), _ -> ()
                   | _, l ->
                       bad_dump l
                         "expected OFF or ON for foreign_keys")
               | "user_version" -> (
                   match next () with
                   | Dt_int v, l ->
                       if v < 0L then
                         bad_dump l "negative user_version"
                       else if
                         v
                         > Int64.of_int current_schema_version
                       then
                         raise
                           (Classified_error
                              (classified Unsupported_file
                                 ("dump user_version "
                                 ^ Int64.to_string v
                                 ^ " is newer than this build \
                                    supports (up to "
                                 ^ string_of_int
                                     current_schema_version
                                 ^ ")")))
                       else schema_version := Some (Int64.to_int v)
                   | _, l ->
                       bad_dump l
                         "expected integer user_version")
               | other ->
                   bad_dump line ("unsupported PRAGMA " ^ other));
              expect_punct ';';
              statements ()
            end
          | "BEGIN" -> begin
              ignore (next ());
              if !in_txn then bad_dump line "nested BEGIN";
              ignore
                (accept_word "DEFERRED"
                || accept_word "IMMEDIATE"
                || accept_word "EXCLUSIVE");
              ignore (accept_word "TRANSACTION");
              expect_punct ';';
              in_txn := true;
              statements ()
            end
          | "COMMIT" -> begin
              ignore (next ());
              if not !in_txn then
                bad_dump line "COMMIT without BEGIN";
              ignore (accept_word "TRANSACTION");
              expect_punct ';';
              in_txn := false;
              statements ()
            end
          | "CREATE" -> begin
              ignore (next ());
              match next () with
              | Dt_word w2, _
                when String.uppercase_ascii w2 = "TABLE" ->
                  if accept_word "IF" then begin
                    expect_word "NOT";
                    expect_word "EXISTS"
                  end;
                  let name = ident () in
                  expect_punct '(';
                  let cols =
                    match peek () with
                    | Some (Dt_punct ')', _) -> []
                    | _ ->
                        let rec collect acc =
                          let col = ident () in
                          match peek () with
                          | Some (Dt_punct ',', _) ->
                              ignore (next ());
                              collect (col :: acc)
                          | _ -> List.rev (col :: acc)
                        in
                        collect []
                  in
                  expect_punct ')';
                  expect_punct ';';
                  if find_table db name <> None then
                    bad_dump line ("duplicate table " ^ name);
                  or_bad line
                    (create_table_classified db name cols);
                  statements ()
              | Dt_word w2, _
                when String.uppercase_ascii w2 = "INDEX" ->
                  if accept_word "IF" then begin
                    expect_word "NOT";
                    expect_word "EXISTS"
                  end;
                  let _idx_name = ident () in
                  expect_word "ON";
                  let table = ident () in
                  expect_punct '(';
                  let column = ident () in
                  expect_punct ')';
                  expect_punct ';';
                  indexes := !indexes @ [ (table, column, line) ];
                  statements ()
              | _, l -> bad_dump l "unsupported CREATE"
            end
          | "INSERT" -> begin
              ignore (next ());
              expect_word "INTO";
              let name = ident () in
              let table =
                match find_table db name with
                | Some t -> t
                | None ->
                    bad_dump line
                      ("INSERT into unknown table " ^ name)
              in
              (* optional column list, mapped by name;
                 omitted columns are NULL *)
              let target_columns =
                match peek () with
                | Some (Dt_punct '(', _) ->
                    ignore (next ());
                    let rec collect acc =
                      let col = ident () in
                      if
                        column_index table.columns col = None
                      then
                        bad_dump line
                          ("INSERT into unknown column " ^ name
                          ^ "." ^ col);
                      if List.mem col acc then
                        bad_dump line
                          ("INSERT column listed twice: " ^ col);
                      match peek () with
                      | Some (Dt_punct ',', _) ->
                          ignore (next ());
                          collect (col :: acc)
                      | _ -> List.rev (col :: acc)
                    in
                    let cols = collect [] in
                    expect_punct ')';
                    cols
                | _ -> table.columns
              in
              expect_word "VALUES";
              let rec row_groups () =
                expect_punct '(';
                let cells =
                  match peek () with
                  | Some (Dt_punct ')', _) -> []
                  | _ ->
                      let cell () =
                        match next () with
                        | Dt_word w, _
                          when String.uppercase_ascii w = "NULL"
                          ->
                            Null
                        | Dt_int v, _ -> Int v
                        | Dt_string s, _ -> Text s
                        | Dt_blob s, _ -> Text s
                        | _, l -> bad_dump l "bad cell literal"
                      in
                      let rec collect acc =
                        let c = cell () in
                        match peek () with
                        | Some (Dt_punct ',', _) ->
                            ignore (next ());
                            collect (c :: acc)
                        | _ -> List.rev (c :: acc)
                      in
                      collect []
                in
                expect_punct ')';
                if List.length cells <> List.length target_columns
                then
                  bad_dump line
                    ("column count mismatch for " ^ name);
                let row =
                  List.map
                    (fun col ->
                      match
                        let rec find_idx idx = function
                          | [] -> None
                          | c :: rest ->
                              if c = col then Some idx
                              else find_idx (idx + 1) rest
                        in
                        find_idx 0 target_columns
                      with
                      | Some idx -> List.nth cells idx
                      | None -> Null)
                    table.columns
                in
                or_bad line (insert_classified db name row);
                incr rows_total;
                match peek () with
                | Some (Dt_punct ',', _) ->
                    ignore (next ());
                    row_groups ()
                | _ -> ()
              in
              row_groups ();
              expect_punct ';';
              statements ()
            end
          | other ->
              bad_dump line ("unsupported statement " ^ other))
      | Some (_, line) -> bad_dump line "unexpected token"
    in
    with_fk_suspended db statements;
    if not !saw_statement then bad_dump 1 "empty dump";
    if !in_txn then
      bad_dump (last_line ())
        "BEGIN without COMMIT (truncated dump?)";
    List.iter
      (fun (table, column, line) ->
        match create_index db table column with
        | Ok () -> ()
        | Error msg -> bad_dump line msg)
      !indexes;
    (match !schema_version with
     | Some v -> db.schema_version <- v
     | None -> ());
    clear_journal db;
    db.journal_base_frames <- 0;
    db.journal_base_real_frames <- 0;
    Ok
      ( db,
        { im_tables = List.length db.tables;
          im_rows = !rows_total;
          im_indexes = List.length db.indexes;
          im_schema_version = db.schema_version } )
  with
  | Bad_dump msg -> Error (classified Other_error msg)
  | Classified_error e -> Error e

let import_dump_file dump_path dst =
  let exists_error () =
    classified Other_error
      ("import: destination exists: " ^ dst
      ^ "; import never clobbers")
  in
  let dst_state =
    try
      ignore (Unix.lstat dst);
      `Exists
    with
    | Unix.Unix_error (Unix.ENOENT, _, _) -> `Absent
    | Unix.Unix_error (e, _, _) ->
        `Error
          (classified Io_error
             ("import: " ^ Unix.error_message e))
  in
  match dst_state with
  | `Exists -> Error (exists_error ())
  | `Error e -> Error e
  | `Absent -> (
      let text_result =
        try
          let ic = open_in_bin dump_path in
          Ok
            (Fun.protect
               ~finally:(fun () -> close_in_noerr ic)
               (fun () -> In_channel.input_all ic))
        with Sys_error msg ->
          Error (classified Io_error ("import: " ^ msg))
      in
      match text_result with
      | Error e -> Error e
      | Ok text -> (
          match import_dump text with
          | Error e -> Error e
          | Ok (db, report) -> (
              (* snapshot to a unique temp, then land it
                 without clobbering (recover's rule) *)
              let tmp = ref None in
              let unlink_tmp () =
                match !tmp with
                | Some t ->
                    (try Unix.unlink t
                     with Unix.Unix_error _ -> ())
                | None -> ()
              in
              try
                let tmp_name, tmp_fd = open_unique_tmp dst in
                tmp := Some tmp_name;
                Unix.close tmp_fd;
                Unix.unlink tmp_name;
                match save_snapshot db tmp_name with
                | Error e ->
                    unlink_tmp ();
                    Error e
                | Ok () -> (
                    try
                      Unix.link tmp_name dst;
                      unlink_tmp ();
                      fsync_dir dst;
                      (try Unix.chmod dst 0o600
                       with Unix.Unix_error _ -> ());
                      Ok report
                    with
                    | Unix.Unix_error (Unix.EEXIST, _, _) ->
                        unlink_tmp ();
                        Error (exists_error ())
                    | Unix.Unix_error (e, _, _) ->
                        unlink_tmp ();
                        Error
                          (classified Io_error
                             ("import: "
                             ^ Unix.error_message e)))
              with Unix.Unix_error (e, _, _) ->
                unlink_tmp ();
                Error
                  (classified Io_error
                     ("import: " ^ Unix.error_message e)))))

(* ---- Phase 162: backup / backup-rotate (sqlite3
   .backup / Online Backup analogue) ----

   [backup_db db dst] takes an online consistent
   snapshot of the open db's current logical state --
   unsaved journal ops included, since the in-memory
   tables already carry them -- into a fresh DUCKDB7
   file at [dst].  [backup_file src dst] is the same
   snapshot of a file's state, loaded without migrating
   (the dump_file rule: the source is only read,
   byte-identical afterwards whatever its format or
   schema version; a torn journal tail backs up the
   clean prefix, phase 42).  The snapshot is a state
   copy, not a re-insert: tables (creation order,
   columns, rows -- FK orphans and zero-column tables
   included), declared indexes and the schema version
   carry over exactly, materialized into a throwaway
   db value whose snapshot lands at [dst] by the usual
   unique-temp + rename, so an existing [dst] is
   overwritten atomically (sqlite .backup semantics)
   and a failed backup -- unreadable / corrupt /
   future-format source, unwritable destination --
   leaves any existing [dst] in place.  The source db
   is not disturbed: its base file, journal and base
   binding are untouched (lazy tables materialize in
   memory, nothing more), so a later [save] still
   appends to the source path and the backup never
   gains later rows.  Backing up onto the source file
   itself (same path, symlink or hard-link alias) is
   an [Other_error] refusal, never a compaction in
   disguise.  Errors are the phase-71 classified kinds:
   missing source / unwritable destination [Io_error],
   corrupt source [Corrupt_file], future format
   [Unsupported_file]; no bare exceptions.  The whole
   state materializes to snapshot it (the dump bound);
   a streaming page-copy backup is future CLI work,
   not claimed.  Concurrent writers are the caller's
   bound, as with dump / integrity / recover: the
   snapshot is consistent for this db value under its
   lock, not against another process rewriting [src].

   [backup_rotate src dir keep_n] is the periodic
   interface: a timestamped snapshot
   [<stem>-YYYYMMDD-HHMMSS-NNN.duck] in [dir] (created
   if absent; [stem] is the source basename minus a
   [.duck] suffix, [NNN] a same-second sequence so
   names sort in creation order), then deletion of
   this API's own older snapshots past the newest
   [keep_n].  Only names matching that exact pattern
   count or are deleted -- foreign files in [dir] are
   never touched -- and a failed backup deletes
   nothing.  Scheduling is external (cron / a timer
   calls this); duck runs no background thread.
   [keep_n < 1] is an [Other_error] before anything
   is created or deleted. *)

type backup_report = {
  bk_tables : int;
  bk_rows : int;
  bk_indexes : int;
  bk_bytes : int; (* destination file size *)
  bk_schema_version : int;
}

type backup_rotate_report = {
  br_path : string; (* snapshot just created *)
  br_bytes : int;
  br_tables : int;
  br_rows : int;
  br_deleted : string list; (* basenames, oldest first *)
}

let backup_same_file a b =
  try
    let sa = Unix.stat a and sb = Unix.stat b in
    sa.Unix.st_ino = sb.Unix.st_ino
    && sa.Unix.st_dev = sb.Unix.st_dev
  with Unix.Unix_error _ -> a = b

let backup_db db dst =
  match db.base_path with
  | Some base when backup_same_file base dst ->
      Error
        (classified Other_error
           "backup: destination is the source file")
  | _ -> (
      (* clone the logical state into a throwaway db;
         the source keeps its journal and base binding *)
      let fresh = open_db () in
      fresh.schema_version <- db.schema_version;
      let rows_total = ref 0 in
      let rec copy_tables acc = function
        | [] -> Ok (List.rev acc)
        | t :: rest -> (
            match materialize_classified t with
            | Error e -> Error e
            | Ok () ->
                if
                  List.exists
                    (fun row ->
                      List.length row <> t.n_columns)
                    t.rows
                then
                  Error
                    (classified Other_error
                       ("backup: row width mismatch in table "
                       ^ t.name))
                else begin
                  rows_total := !rows_total + t.row_count;
                  copy_tables
                    (make_table t.name t.columns t.rows
                       t.row_count None
                    :: acc)
                    rest
                end)
      in
      match copy_tables [] db.tables with
      | Error e -> Error e
      | Ok tables -> (
          fresh.tables <- tables;
          let bad_index =
            List.find_opt
              (fun ki ->
                match find_table fresh ki.ki_table with
                | Some t ->
                    column_index t.columns ki.ki_column
                    = None
                | None -> true)
              db.indexes
          in
          match bad_index with
          | Some ki ->
              Error
                (classified Other_error
                   ("backup: declared index on unknown column: "
                   ^ ki.ki_table ^ "." ^ ki.ki_column))
          | None -> (
              fresh.indexes <-
                List.map
                  (fun ki ->
                    { ki_table = ki.ki_table;
                      ki_column = ki.ki_column;
                      ki_snap = None; ki_cache = None;
                      ki_sorted = None;
                      ki_cache_streamed_bytes = 0 })
                  db.indexes;
              match save_snapshot fresh dst with
              | Error e ->
                  (* save_snapshot already classified the
                     failure; only the verb changes *)
                  let message =
                    if
                      String.length e.message >= 6
                      && String.sub e.message 0 6 = "save: "
                    then
                      "backup: "
                      ^ String.sub e.message 6
                          (String.length e.message - 6)
                    else e.message
                  in
                  Error { e with message }
              | Ok () -> (
                  try
                    Ok
                      { bk_tables = List.length tables;
                        bk_rows = !rows_total;
                        bk_indexes = List.length db.indexes;
                        bk_bytes =
                          (Unix.stat dst).Unix.st_size;
                        bk_schema_version =
                          db.schema_version }
                  with Unix.Unix_error (e, _, _) ->
                    Error
                      (classified Io_error
                         ("backup: "
                         ^ Unix.error_message e))))))

let backup_file src dst =
  if backup_same_file src dst then
    Error
      (classified Other_error
         "backup: destination is the source file")
  else
    Result.bind (load_no_migrate src) (fun db ->
        backup_db db dst)

let backup_rotate src dir keep_n =
  if keep_n < 1 then
    Error
      (classified Other_error
         "backup-rotate: keep_n must be >= 1")
  else
    let dir_ready =
      try
        if Sys.is_directory dir then Ok ()
        else
          Error
            (classified Io_error
               ("backup-rotate: not a directory: " ^ dir))
      with Sys_error _ -> (
        try
          Unix.mkdir dir 0o755;
          Ok ()
        with Unix.Unix_error (e, _, _) ->
          Error
            (classified Io_error
               ("backup-rotate: " ^ Unix.error_message e)))
    in
    Result.bind dir_ready (fun () ->
        let base = Filename.basename src in
        let stem =
          if Filename.check_suffix base ".duck" then
            Filename.chop_suffix base ".duck"
          else base
        in
        let tm = Unix.localtime (Unix.time ()) in
        let stamp =
          Printf.sprintf "%04d%02d%02d-%02d%02d%02d"
            (tm.Unix.tm_year + 1900) (tm.Unix.tm_mon + 1)
            tm.Unix.tm_mday tm.Unix.tm_hour tm.Unix.tm_min
            tm.Unix.tm_sec
        in
        let rec pick n =
          let path =
            Filename.concat dir
              (Printf.sprintf "%s-%s-%03d.duck" stem stamp n)
          in
          if Sys.file_exists path then pick (n + 1) else path
        in
        let dst = pick 0 in
        Result.bind (backup_file src dst) (fun report ->
            (* only this API's own snapshot names count:
               <stem>-<8 digits>-<6 digits>-<3 digits>.duck *)
            let prefix = stem ^ "-" in
            let is_own name =
              let plen = String.length prefix in
              String.length name = plen + 8 + 1 + 6 + 1 + 3 + 5
              && String.sub name 0 plen = prefix
              && Filename.check_suffix name ".duck"
              &&
              let digits from len =
                let rec go i =
                  i = from + len
                  || (name.[i] >= '0' && name.[i] <= '9'
                     && go (i + 1))
                in
                go from
              in
              digits plen 8
              && name.[plen + 8] = '-'
              && digits (plen + 9) 6
              && name.[plen + 15] = '-'
              && digits (plen + 16) 3
            in
            match
              (try Ok (Sys.readdir dir)
               with Sys_error msg -> Error msg)
            with
            | Error msg ->
                Error
                  (classified Io_error
                     ("backup-rotate: " ^ msg))
            | Ok entries ->
                let own =
                  entries |> Array.to_list
                  |> List.filter is_own
                  |> List.sort String.compare
                in
                let excess = List.length own - keep_n in
                let deleted = ref [] in
                let failed = ref [] in
                List.iteri
                  (fun i name ->
                    if i < excess then
                      try
                        Sys.remove (Filename.concat dir name);
                        deleted := name :: !deleted
                      with Sys_error _ ->
                        failed := name :: !failed)
                  own;
                if !failed <> [] then
                  Error
                    (classified Io_error
                       ("backup-rotate: snapshot created at "
                       ^ dst
                       ^ " but could not delete old \
                          snapshot(s): "
                       ^ String.concat ", "
                           (List.rev !failed)))
                else
                  Ok
                    { br_path = dst;
                      br_bytes = report.bk_bytes;
                      br_tables = report.bk_tables;
                      br_rows = report.bk_rows;
                      br_deleted = List.rev !deleted }))

(* ---- Phase 84: thread serialization of entry points ----

   Every db-first function defined above is rebound here
   to run under [with_db_lock].  The original bindings
   remain what internal callers use, and internal calls
   always run inside an entry point's critical section
   (or on a db not yet shared: load/migration), so the
   whole operation is atomic against other threads
   sharing the db value, at one lock acquisition per
   outermost call.  Partial application still works:
   each wrapper is eta-expanded to the function's full
   arity (labels and optionals included), so the lock
   is taken when the last argument lands, not before.

   This list is generated from the module interface
   (ocamlc -I +threads -i, every [val] whose first
   argument is [db]: 376 wrapped of 378, the other two
   being the lock itself); a new db-first entry point
   must be added here
   or it silently bypasses the lock.  [with_db_lock] /
   [with_lock] are the lock itself and stay unwrapped;
   [drop_snap_fd] / [after_fork] are hand-written below
   because [after_fork] must reset inherited lock state
   before it can lock anything. *)

let tail_status db =
  with_db_lock db (fun () -> tail_status db)

let incomplete_tail_dropped_bytes db =
  with_db_lock db (fun () -> incomplete_tail_dropped_bytes db)

let record_change db a1 a2 a3 =
  with_db_lock db (fun () -> record_change db a1 a2 a3)

let change_seq db =
  with_db_lock db (fun () -> change_seq db)

let changes_since db a1 =
  with_db_lock db (fun () -> changes_since db a1)

let journal db a1 a2 =
  with_db_lock db (fun () -> journal db a1 a2)

let mutation_stamp db a1 =
  with_db_lock db (fun () -> mutation_stamp db a1)

let find_table db a1 =
  with_db_lock db (fun () -> find_table db a1)

let keyed_rows_opt db a1 a2 a3 =
  with_db_lock db (fun () -> keyed_rows_opt db a1 a2 a3)

let keyed_meta_opt db a1 a2 a3 =
  with_db_lock db (fun () -> keyed_meta_opt db a1 a2 a3)

let keyed_meta_classified_opt db a1 a2 a3 =
  with_db_lock db (fun () -> keyed_meta_classified_opt db a1 a2 a3)

let keyed_first db a1 a2 a3 a4 a5 =
  with_db_lock db (fun () -> keyed_first db a1 a2 a3 a4 a5)

let keyed_first_classified db a1 a2 a3 a4 a5 =
  with_db_lock db (fun () -> keyed_first_classified db a1 a2 a3 a4 a5)

let keyed_list db a1 a2 a3 a4 a5 =
  with_db_lock db (fun () -> keyed_list db a1 a2 a3 a4 a5)

let keyed_list_classified db a1 a2 a3 a4 a5 =
  with_db_lock db (fun () -> keyed_list_classified db a1 a2 a3 a4 a5)

let scan_list_by db a1 a2 a3 a4 =
  with_db_lock db (fun () -> scan_list_by db a1 a2 a3 a4)

let scan_list_by_classified db a1 a2 a3 a4 =
  with_db_lock db (fun () -> scan_list_by_classified db a1 a2 a3 a4)

let invalidate_indexes db a1 =
  with_db_lock db (fun () -> invalidate_indexes db a1)

let index_note_insert db a1 a2 =
  with_db_lock db (fun () -> index_note_insert db a1 a2)

let fk_suspended db =
  with_db_lock db (fun () -> fk_suspended db)

let with_fk_suspended db a1 =
  with_db_lock db (fun () -> with_fk_suspended db a1)

let fk_parent_exists db a1 a2 =
  with_db_lock db (fun () -> fk_parent_exists db a1 a2)

let fk_check_row db a1 a2 ?old a4 =
  with_db_lock db (fun () -> fk_check_row db a1 a2 ?old a4)

let fk_check_parent_key db a1 a2 a3 a4 =
  with_db_lock db (fun () -> fk_check_parent_key db a1 a2 a3 a4)

(* Phase 94: classified write cores / twins take the same
   per-db lock as their plain forms. *)
let fk_check_parent_key_classified db a1 a2 a3 a4 =
  with_db_lock db (fun () -> fk_check_parent_key_classified db a1 a2 a3 a4)

let raw_map_rows db a1 a2 =
  with_db_lock db (fun () -> raw_map_rows db a1 a2)

let map_rows_journal db a1 a2 =
  with_db_lock db (fun () -> map_rows_journal db a1 a2)

let map_rows_journal_classified db a1 a2 =
  with_db_lock db (fun () -> map_rows_journal_classified db a1 a2)

let fk_cascade db a1 a2 a3 =
  with_db_lock db (fun () -> fk_cascade db a1 a2 a3)

let fk_cascade_one db a1 a2 a3 a4 =
  with_db_lock db (fun () -> fk_cascade_one db a1 a2 a3 a4)

let create_table db a1 a2 =
  with_db_lock db (fun () -> create_table db a1 a2)

(* Phase 87: classified generic-write / identity-getter
   entries take the same per-db lock as their twins. *)
let create_table_classified db a1 a2 =
  with_db_lock db (fun () -> create_table_classified db a1 a2)

let insert db a1 a2 =
  with_db_lock db (fun () -> insert db a1 a2)

let insert_classified db a1 a2 =
  with_db_lock db (fun () -> insert_classified db a1 a2)

let select_all db a1 =
  with_db_lock db (fun () -> select_all db a1)

(* Phase 85: classified query entries take the same
   per-db lock as their string twins. *)
let select_all_classified db a1 =
  with_db_lock db (fun () -> select_all_classified db a1)

let materialize_table_classified db a1 =
  with_db_lock db (fun () -> materialize_table_classified db a1)

let table_materialized db a1 =
  with_db_lock db (fun () -> table_materialized db a1)

let materialize_streamed_bytes db a1 =
  with_db_lock db (fun () -> materialize_streamed_bytes db a1)

let delete_where db a1 a2 =
  with_db_lock db (fun () -> delete_where db a1 a2)

let delete_where_classified db a1 a2 =
  with_db_lock db (fun () -> delete_where_classified db a1 a2)

let kv_init db =
  with_db_lock db (fun () -> kv_init db)

let kv_get db a1 =
  with_db_lock db (fun () -> kv_get db a1)

let kv_get_classified db a1 =
  with_db_lock db (fun () -> kv_get_classified db a1)

let kv_set db ~now_ms a2 a3 =
  with_db_lock db (fun () -> kv_set db ~now_ms a2 a3)

(* Phase 95: identity-write classified twins take the same
   per-db lock as their plain forms. *)
let kv_set_classified db ~now_ms a2 a3 =
  with_db_lock db (fun () -> kv_set_classified db ~now_ms a2 a3)

let kv_set_many db ~now_ms a2 =
  with_db_lock db (fun () -> kv_set_many db ~now_ms a2)

let kv_set_many_classified db ~now_ms a2 =
  with_db_lock db (fun () -> kv_set_many_classified db ~now_ms a2)

let kv_delete db a1 =
  with_db_lock db (fun () -> kv_delete db a1)

let kv_delete_classified db a1 =
  with_db_lock db (fun () -> kv_delete_classified db a1)

let kv_delete_many db a1 =
  with_db_lock db (fun () -> kv_delete_many db a1)

let kv_delete_many_classified db a1 =
  with_db_lock db (fun () -> kv_delete_many_classified db a1)

let kv_scan_prefix db a1 =
  with_db_lock db (fun () -> kv_scan_prefix db a1)

let kv_scan_prefix_classified db a1 =
  with_db_lock db (fun () -> kv_scan_prefix_classified db a1)

let kv_rows db =
  with_db_lock db (fun () -> kv_rows db)

let kv_rows_classified db =
  with_db_lock db (fun () -> kv_rows_classified db)

let machine_init db =
  with_db_lock db (fun () -> machine_init db)

let machine_insert_ignore db ~now_ms a2 =
  with_db_lock db (fun () -> machine_insert_ignore db ~now_ms a2)

let machine_insert_ignore_classified db ~now_ms a2 =
  with_db_lock db (fun () ->
      machine_insert_ignore_classified db ~now_ms a2)

let machine_set_key db a1 a2 =
  with_db_lock db (fun () -> machine_set_key db a1 a2)

let machine_set_key_classified db a1 a2 =
  with_db_lock db (fun () -> machine_set_key_classified db a1 a2)

let machine_delete db a1 =
  with_db_lock db (fun () -> machine_delete db a1)

let machine_delete_classified db a1 =
  with_db_lock db (fun () -> machine_delete_classified db a1)

let machine_all db =
  with_db_lock db (fun () -> machine_all db)

let machine_all_classified db =
  with_db_lock db (fun () -> machine_all_classified db)

let account_state_init db =
  with_db_lock db (fun () -> account_state_init db)

let account_state_get db =
  with_db_lock db (fun () -> account_state_get db)

let account_state_get_classified db =
  with_db_lock db (fun () -> account_state_get_classified db)

let account_state_set db a1 a2 =
  with_db_lock db (fun () -> account_state_set db a1 a2)

let account_state_set_classified db a1 a2 =
  with_db_lock db (fun () -> account_state_set_classified db a1 a2)

let account_state_clear db =
  with_db_lock db (fun () -> account_state_clear db)

let account_state_clear_classified db =
  with_db_lock db (fun () -> account_state_clear_classified db)

let account_state_clear_active db a1 =
  with_db_lock db (fun () -> account_state_clear_active db a1)

let account_state_clear_active_classified db a1 =
  with_db_lock db (fun () ->
      account_state_clear_active_classified db a1)

let permission_init db =
  with_db_lock db (fun () -> permission_init db)

let permission_list db a1 =
  with_db_lock db (fun () -> permission_list db a1)

let permission_list_classified db a1 =
  with_db_lock db (fun () -> permission_list_classified db a1)

let permission_insert_ignore db a1 =
  with_db_lock db (fun () -> permission_insert_ignore db a1)

let permission_insert_ignore_classified db a1 =
  with_db_lock db (fun () -> permission_insert_ignore_classified db a1)

let permission_update db ~id ~action ~resource ~now_ms =
  with_db_lock db (fun () -> permission_update db ~id ~action ~resource ~now_ms)

let permission_update_classified db ~id ~action ~resource ~now_ms =
  with_db_lock db (fun () ->
      permission_update_classified db ~id ~action ~resource ~now_ms)

let permission_delete db a1 =
  with_db_lock db (fun () -> permission_delete db a1)

let permission_delete_classified db a1 =
  with_db_lock db (fun () -> permission_delete_classified db a1)

let event_sequence_init db =
  with_db_lock db (fun () -> event_sequence_init db)

let event_sequence_get db a1 =
  with_db_lock db (fun () -> event_sequence_get db a1)

let event_sequence_get_classified db a1 =
  with_db_lock db (fun () -> event_sequence_get_classified db a1)

let event_sequence_put db a1 a2 a3 =
  with_db_lock db (fun () -> event_sequence_put db a1 a2 a3)

let event_sequence_put_classified db a1 a2 a3 =
  with_db_lock db (fun () -> event_sequence_put_classified db a1 a2 a3)

let event_sequence_claim db a1 a2 =
  with_db_lock db (fun () -> event_sequence_claim db a1 a2)

let event_sequence_claim_classified db a1 a2 =
  with_db_lock db (fun () -> event_sequence_claim_classified db a1 a2)

let event_sequence_release db a1 a2 =
  with_db_lock db (fun () -> event_sequence_release db a1 a2)

let event_sequence_release_classified db a1 a2 =
  with_db_lock db (fun () -> event_sequence_release_classified db a1 a2)

let event_sequence_append db a1 a2 =
  with_db_lock db (fun () -> event_sequence_append db a1 a2)

let event_sequence_append_classified db a1 a2 =
  with_db_lock db (fun () -> event_sequence_append_classified db a1 a2)

let event_sequence_upsert db a1 a2 ~only_raise =
  with_db_lock db (fun () -> event_sequence_upsert db a1 a2 ~only_raise)

let event_sequence_upsert_classified db a1 a2 ~only_raise =
  with_db_lock db (fun () -> event_sequence_upsert_classified db a1 a2 ~only_raise)

let session_message_init db =
  with_db_lock db (fun () -> session_message_init db)

let session_message_all db =
  with_db_lock db (fun () -> session_message_all db)

let session_message_all_classified db =
  with_db_lock db (fun () -> session_message_all_classified db)

let session_message_index db =
  with_db_lock db (fun () -> session_message_index db)

let session_message_index_add db a1 =
  with_db_lock db (fun () -> session_message_index_add db a1)

let session_message_get db a1 =
  with_db_lock db (fun () -> session_message_get db a1)

let session_message_get_classified db a1 =
  with_db_lock db (fun () -> session_message_get_classified db a1)

let session_message_get_gen db a1 ~cache_empty_on_error =
  with_db_lock db
    (fun () -> session_message_get_gen db a1 ~cache_empty_on_error)

let session_message_seq_of db a1 a2 =
  with_db_lock db (fun () -> session_message_seq_of db a1 a2)

let session_message_list db a1 ?desc ?limit ?type_ a5 =
  with_db_lock db (fun () -> session_message_list db a1 ?desc ?limit ?type_ a5)

let session_message_list_classified db a1 ?desc ?limit ?type_ a5 =
  with_db_lock db (fun () -> session_message_list_classified db a1 ?desc ?limit ?type_ a5)

let session_message_append db ~id ~session_id ~type_ ~created ~data =
  with_db_lock db (fun () -> session_message_append db ~id ~session_id ~type_ ~created ~data)

let session_message_append_classified db ~id ~session_id ~type_ ~created ~data =
  with_db_lock db (fun () -> session_message_append_classified db ~id ~session_id ~type_ ~created ~data)

let session_message_insert db a1 =
  with_db_lock db (fun () -> session_message_insert db a1)

let session_message_insert_classified db a1 =
  with_db_lock db (fun () -> session_message_insert_classified db a1)

let session_message_insert_unchecked db a1 =
  with_db_lock db (fun () -> session_message_insert_unchecked db a1)

let session_message_insert_unchecked_classified db a1 =
  with_db_lock db (fun () -> session_message_insert_unchecked_classified db a1)

let session_message_update db ~session_id ~id ~type_ ~updated ~data =
  with_db_lock db (fun () -> session_message_update db ~session_id ~id ~type_ ~updated ~data)

let session_message_update_classified db ~session_id ~id ~type_ ~updated ~data =
  with_db_lock db (fun () -> session_message_update_classified db ~session_id ~id ~type_ ~updated ~data)

let session_message_delete db a1 =
  with_db_lock db (fun () -> session_message_delete db a1)

let session_message_delete_classified db a1 =
  with_db_lock db (fun () -> session_message_delete_classified db a1)

let session_message_delete_session db a1 =
  with_db_lock db (fun () -> session_message_delete_session db a1)

let session_message_delete_session_classified db a1 =
  with_db_lock db (fun () -> session_message_delete_session_classified db a1)

let session_v2_init db =
  with_db_lock db (fun () -> session_v2_init db)

let session_v2_all db =
  with_db_lock db (fun () -> session_v2_all db)

let session_v2_all_classified db =
  with_db_lock db (fun () -> session_v2_all_classified db)

let session_v2_get db a1 =
  with_db_lock db (fun () -> session_v2_get db a1)

let session_v2_get_classified db a1 =
  with_db_lock db (fun () -> session_v2_get_classified db a1)

let session_v2_exists db a1 =
  with_db_lock db (fun () -> session_v2_exists db a1)

let session_v2_exists_classified db a1 =
  with_db_lock db (fun () -> session_v2_exists_classified db a1)

let session_v2_upsert db a1 =
  with_db_lock db (fun () -> session_v2_upsert db a1)

let session_v2_delete db a1 =
  with_db_lock db (fun () -> session_v2_delete db a1)

let session_v2_touch db a1 a2 =
  with_db_lock db (fun () -> session_v2_touch db a1 a2)

(* Phase 99: session_v2/project write classified twins take
   the same per-db lock as their plain forms. *)
let session_v2_upsert_classified db a1 =
  with_db_lock db (fun () -> session_v2_upsert_classified db a1)

let session_v2_delete_classified db a1 =
  with_db_lock db (fun () -> session_v2_delete_classified db a1)

let session_v2_touch_classified db a1 a2 =
  with_db_lock db (fun () -> session_v2_touch_classified db a1 a2)

let project_init db =
  with_db_lock db (fun () -> project_init db)

let project_all db =
  with_db_lock db (fun () -> project_all db)

let project_all_classified db =
  with_db_lock db (fun () -> project_all_classified db)

let project_get db a1 =
  with_db_lock db (fun () -> project_get db a1)

let project_get_classified db a1 =
  with_db_lock db (fun () -> project_get_classified db a1)

let project_insert_ignore db a1 =
  with_db_lock db (fun () -> project_insert_ignore db a1)

let project_upsert db ~id ~worktree ~vcs ~name ~now_ms =
  with_db_lock db (fun () -> project_upsert db ~id ~worktree ~vcs ~name ~now_ms)

let project_ensure db ~id ~worktree ~now_ms =
  with_db_lock db (fun () -> project_ensure db ~id ~worktree ~now_ms)

let project_delete db a1 =
  with_db_lock db (fun () -> project_delete db a1)

let project_insert_ignore_classified db a1 =
  with_db_lock db (fun () -> project_insert_ignore_classified db a1)

let project_upsert_classified db ~id ~worktree ~vcs ~name ~now_ms =
  with_db_lock db (fun () ->
      project_upsert_classified db ~id ~worktree ~vcs ~name ~now_ms)

let project_ensure_classified db ~id ~worktree ~now_ms =
  with_db_lock db (fun () ->
      project_ensure_classified db ~id ~worktree ~now_ms)

let project_delete_classified db a1 =
  with_db_lock db (fun () -> project_delete_classified db a1)

let workspace_init db =
  with_db_lock db (fun () -> workspace_init db)

let workspace_all db =
  with_db_lock db (fun () -> workspace_all db)

let workspace_all_classified db =
  with_db_lock db (fun () -> workspace_all_classified db)

let workspace_get db a1 =
  with_db_lock db (fun () -> workspace_get db a1)

let workspace_get_classified db a1 =
  with_db_lock db (fun () -> workspace_get_classified db a1)

let workspace_upsert db a1 =
  with_db_lock db (fun () -> workspace_upsert db a1)

let workspace_touch db a1 a2 =
  with_db_lock db (fun () -> workspace_touch db a1 a2)

let workspace_delete db a1 =
  with_db_lock db (fun () -> workspace_delete db a1)

(* Phase 100: workspace/project_directory/worktree/space
   write classified twins take the same per-db lock as
   their plain forms. *)
let workspace_upsert_classified db a1 =
  with_db_lock db (fun () -> workspace_upsert_classified db a1)

let workspace_touch_classified db a1 a2 =
  with_db_lock db (fun () -> workspace_touch_classified db a1 a2)

let workspace_delete_classified db a1 =
  with_db_lock db (fun () -> workspace_delete_classified db a1)

let project_directory_init db =
  with_db_lock db (fun () -> project_directory_init db)

let project_directory_all db =
  with_db_lock db (fun () -> project_directory_all db)

let project_directory_all_classified db =
  with_db_lock db (fun () -> project_directory_all_classified db)

let project_directory_list db a1 =
  with_db_lock db (fun () -> project_directory_list db a1)

let project_directory_list_classified db a1 =
  with_db_lock db (fun () -> project_directory_list_classified db a1)

let project_directory_get db a1 a2 =
  with_db_lock db (fun () -> project_directory_get db a1 a2)

let project_directory_get_classified db a1 a2 =
  with_db_lock db (fun () -> project_directory_get_classified db a1 a2)

let project_directory_upsert db a1 =
  with_db_lock db (fun () -> project_directory_upsert db a1)

let project_directory_insert_ignore db a1 =
  with_db_lock db (fun () -> project_directory_insert_ignore db a1)

let project_directory_delete db a1 a2 =
  with_db_lock db (fun () -> project_directory_delete db a1 a2)

let project_directory_upsert_classified db a1 =
  with_db_lock db (fun () -> project_directory_upsert_classified db a1)

let project_directory_insert_ignore_classified db a1 =
  with_db_lock db
    (fun () -> project_directory_insert_ignore_classified db a1)

let project_directory_delete_classified db a1 a2 =
  with_db_lock db
    (fun () -> project_directory_delete_classified db a1 a2)

let worktree_init db =
  with_db_lock db (fun () -> worktree_init db)

let worktree_all db =
  with_db_lock db (fun () -> worktree_all db)

let worktree_all_classified db =
  with_db_lock db (fun () -> worktree_all_classified db)

let worktree_list db a1 =
  with_db_lock db (fun () -> worktree_list db a1)

let worktree_list_classified db a1 =
  with_db_lock db (fun () -> worktree_list_classified db a1)

let worktree_find db a1 a2 =
  with_db_lock db (fun () -> worktree_find db a1 a2)

let worktree_find_classified db a1 a2 =
  with_db_lock db (fun () -> worktree_find_classified db a1 a2)

let worktree_create db ~project_id ~directory ~strategy ~replace ~now_ms =
  with_db_lock db (fun () -> worktree_create db ~project_id ~directory ~strategy ~replace ~now_ms)

let worktree_delete db a1 a2 =
  with_db_lock db (fun () -> worktree_delete db a1 a2)

let worktree_create_classified db ~project_id ~directory ~strategy
    ~replace ~now_ms =
  with_db_lock db (fun () ->
      worktree_create_classified db ~project_id ~directory ~strategy
        ~replace ~now_ms)

let worktree_delete_classified db a1 a2 =
  with_db_lock db (fun () -> worktree_delete_classified db a1 a2)

let space_init db =
  with_db_lock db (fun () -> space_init db)

let space_all db =
  with_db_lock db (fun () -> space_all db)

let space_all_classified db =
  with_db_lock db (fun () -> space_all_classified db)

let space_get db a1 a2 =
  with_db_lock db (fun () -> space_get db a1 a2)

let space_get_classified db a1 a2 =
  with_db_lock db (fun () -> space_get_classified db a1 a2)

let space_meta_rows db =
  with_db_lock db (fun () -> space_meta_rows db)

let space_meta_rows_classified db =
  with_db_lock db (fun () -> space_meta_rows_classified db)

let space_data_rows db =
  with_db_lock db (fun () -> space_data_rows db)

let space_data_rows_classified db =
  with_db_lock db (fun () -> space_data_rows_classified db)

let space_upsert db a1 =
  with_db_lock db (fun () -> space_upsert db a1)

let space_upsert_batch db a1 =
  with_db_lock db (fun () -> space_upsert_batch db a1)

let space_insert_ignore db a1 =
  with_db_lock db (fun () -> space_insert_ignore db a1)

let space_set_value db ~space ~key ~value =
  with_db_lock db (fun () -> space_set_value db ~space ~key ~value)

let space_purge_tombstones db ~space ~highest =
  with_db_lock db (fun () -> space_purge_tombstones db ~space ~highest)

let space_upsert_classified db a1 =
  with_db_lock db (fun () -> space_upsert_classified db a1)

let space_upsert_batch_classified db a1 =
  with_db_lock db (fun () -> space_upsert_batch_classified db a1)

let space_insert_ignore_classified db a1 =
  with_db_lock db (fun () -> space_insert_ignore_classified db a1)

let space_set_value_classified db ~space ~key ~value =
  with_db_lock db (fun () ->
      space_set_value_classified db ~space ~key ~value)

let space_purge_tombstones_classified db ~space ~highest =
  with_db_lock db (fun () ->
      space_purge_tombstones_classified db ~space ~highest)

let instruction_entry_init db =
  with_db_lock db (fun () -> instruction_entry_init db)

let instruction_entry_all db =
  with_db_lock db (fun () -> instruction_entry_all db)

let instruction_entry_all_classified db =
  with_db_lock db (fun () -> instruction_entry_all_classified db)

let instruction_entry_list db a1 =
  with_db_lock db (fun () -> instruction_entry_list db a1)

let instruction_entry_list_classified db a1 =
  with_db_lock db (fun () -> instruction_entry_list_classified db a1)

let instruction_entry_get db a1 a2 =
  with_db_lock db (fun () -> instruction_entry_get db a1 a2)

let instruction_entry_get_classified db a1 a2 =
  with_db_lock db (fun () -> instruction_entry_get_classified db a1 a2)

let instruction_entry_upsert db a1 =
  with_db_lock db (fun () -> instruction_entry_upsert db a1)

(* Phase 96: instruction-write classified twins take the
   same per-db lock as their plain forms. *)
let instruction_entry_upsert_classified db a1 =
  with_db_lock db (fun () -> instruction_entry_upsert_classified db a1)

let instruction_entry_insert_ignore db a1 =
  with_db_lock db (fun () -> instruction_entry_insert_ignore db a1)

let instruction_entry_insert_ignore_classified db a1 =
  with_db_lock db (fun () ->
      instruction_entry_insert_ignore_classified db a1)

let instruction_entry_copy_session db ~parent_id ~child_id ~now_ms =
  with_db_lock db (fun () -> instruction_entry_copy_session db ~parent_id ~child_id ~now_ms)

let instruction_entry_copy_session_classified db ~parent_id ~child_id
    ~now_ms =
  with_db_lock db (fun () ->
      instruction_entry_copy_session_classified db ~parent_id
        ~child_id ~now_ms)

let instruction_entry_delete_session db a1 =
  with_db_lock db (fun () -> instruction_entry_delete_session db a1)

let instruction_entry_delete_session_classified db a1 =
  with_db_lock db (fun () ->
      instruction_entry_delete_session_classified db a1)

let instruction_state_init db =
  with_db_lock db (fun () -> instruction_state_init db)

let instruction_state_all db =
  with_db_lock db (fun () -> instruction_state_all db)

let instruction_state_all_classified db =
  with_db_lock db (fun () -> instruction_state_all_classified db)

let instruction_state_get db a1 =
  with_db_lock db (fun () -> instruction_state_get db a1)

let instruction_state_get_classified db a1 =
  with_db_lock db (fun () -> instruction_state_get_classified db a1)

let instruction_state_save_current db a1 a2 =
  with_db_lock db (fun () -> instruction_state_save_current db a1 a2)

let instruction_state_save_current_classified db a1 a2 =
  with_db_lock db (fun () ->
      instruction_state_save_current_classified db a1 a2)

let instruction_state_advance db a1 a2 =
  with_db_lock db (fun () -> instruction_state_advance db a1 a2)

let instruction_state_advance_classified db a1 a2 =
  with_db_lock db (fun () ->
      instruction_state_advance_classified db a1 a2)

let instruction_state_insert_ignore db a1 =
  with_db_lock db (fun () -> instruction_state_insert_ignore db a1)

let instruction_state_insert_ignore_classified db a1 =
  with_db_lock db (fun () ->
      instruction_state_insert_ignore_classified db a1)

let instruction_state_delete_session db a1 =
  with_db_lock db (fun () -> instruction_state_delete_session db a1)

let instruction_state_delete_session_classified db a1 =
  with_db_lock db (fun () ->
      instruction_state_delete_session_classified db a1)

let session_inbox_init db =
  with_db_lock db (fun () -> session_inbox_init db)

let session_inbox_all db =
  with_db_lock db (fun () -> session_inbox_all db)

let session_inbox_all_classified db =
  with_db_lock db (fun () -> session_inbox_all_classified db)

let session_inbox_list db =
  with_db_lock db (fun () -> session_inbox_list db)

let session_inbox_list_classified db =
  with_db_lock db (fun () -> session_inbox_list_classified db)

let session_inbox_get db a1 =
  with_db_lock db (fun () -> session_inbox_get db a1)

let session_inbox_get_classified db a1 =
  with_db_lock db (fun () -> session_inbox_get_classified db a1)

let session_inbox_insert_ignore db a1 =
  with_db_lock db (fun () -> session_inbox_insert_ignore db a1)

(* Phase 102: session_inbox/job write classified twins take
   the same per-db lock as their plain forms. *)
let session_inbox_insert_ignore_classified db a1 =
  with_db_lock db (fun () -> session_inbox_insert_ignore_classified db a1)

let session_inbox_delete db a1 =
  with_db_lock db (fun () -> session_inbox_delete db a1)

let session_inbox_delete_classified db a1 =
  with_db_lock db (fun () -> session_inbox_delete_classified db a1)

let session_inbox_set_delivery db a1 a2 =
  with_db_lock db (fun () -> session_inbox_set_delivery db a1 a2)

let session_inbox_set_delivery_classified db a1 a2 =
  with_db_lock db (fun () -> session_inbox_set_delivery_classified db a1 a2)

let session_inbox_set_wake db ~session_id ~id =
  with_db_lock db (fun () -> session_inbox_set_wake db ~session_id ~id)

let session_inbox_set_wake_classified db ~session_id ~id =
  with_db_lock db
    (fun () -> session_inbox_set_wake_classified db ~session_id ~id)

let session_inbox_delete_session db a1 =
  with_db_lock db (fun () -> session_inbox_delete_session db a1)

let session_inbox_delete_session_classified db a1 =
  with_db_lock db (fun () -> session_inbox_delete_session_classified db a1)

let instruction_blob_init db =
  with_db_lock db (fun () -> instruction_blob_init db)

let instruction_blob_all db =
  with_db_lock db (fun () -> instruction_blob_all db)

let instruction_blob_all_classified db =
  with_db_lock db (fun () -> instruction_blob_all_classified db)

let instruction_blob_get db a1 =
  with_db_lock db (fun () -> instruction_blob_get db a1)

let instruction_blob_get_classified db a1 =
  with_db_lock db (fun () -> instruction_blob_get_classified db a1)

let instruction_blob_put db a1 =
  with_db_lock db (fun () -> instruction_blob_put db a1)

let instruction_blob_put_classified db a1 =
  with_db_lock db (fun () -> instruction_blob_put_classified db a1)

let job_init db =
  with_db_lock db (fun () -> job_init db)

let job_all db =
  with_db_lock db (fun () -> job_all db)

let job_all_classified db =
  with_db_lock db (fun () -> job_all_classified db)

let job_get db a1 =
  with_db_lock db (fun () -> job_get db a1)

let job_get_classified db a1 =
  with_db_lock db (fun () -> job_get_classified db a1)

let job_list_session db a1 =
  with_db_lock db (fun () -> job_list_session db a1)

let job_list_session_classified db a1 =
  with_db_lock db (fun () -> job_list_session_classified db a1)

let job_insert db a1 =
  with_db_lock db (fun () -> job_insert db a1)

let job_insert_classified db a1 =
  with_db_lock db (fun () -> job_insert_classified db a1)

let job_upsert db a1 =
  with_db_lock db (fun () -> job_upsert db a1)

let job_upsert_classified db a1 =
  with_db_lock db (fun () -> job_upsert_classified db a1)

let job_update db a1 ~status ~output ~error ~now_ms =
  with_db_lock db (fun () -> job_update db a1 ~status ~output ~error ~now_ms)

let job_update_classified db a1 ~status ~output ~error ~now_ms =
  with_db_lock db
    (fun () -> job_update_classified db a1 ~status ~output ~error ~now_ms)

let job_delete db a1 =
  with_db_lock db (fun () -> job_delete db a1)

let job_delete_classified db a1 =
  with_db_lock db (fun () -> job_delete_classified db a1)

let job_delete_session db a1 =
  with_db_lock db (fun () -> job_delete_session db a1)

let job_delete_session_classified db a1 =
  with_db_lock db (fun () -> job_delete_session_classified db a1)

let account_init db =
  with_db_lock db (fun () -> account_init db)

let account_all db =
  with_db_lock db (fun () -> account_all db)

let account_all_classified db =
  with_db_lock db (fun () -> account_all_classified db)

let account_get db a1 =
  with_db_lock db (fun () -> account_get db a1)

let account_get_classified db a1 =
  with_db_lock db (fun () -> account_get_classified db a1)

let account_list db =
  with_db_lock db (fun () -> account_list db)

let account_list_classified db =
  with_db_lock db (fun () -> account_list_classified db)

let account_insert db a1 =
  with_db_lock db (fun () -> account_insert db a1)

let account_insert_classified db a1 =
  with_db_lock db (fun () -> account_insert_classified db a1)

let account_upsert db a1 =
  with_db_lock db (fun () -> account_upsert db a1)

let account_upsert_classified db a1 =
  with_db_lock db (fun () -> account_upsert_classified db a1)

let account_delete db a1 =
  with_db_lock db (fun () -> account_delete db a1)

let account_delete_classified db a1 =
  with_db_lock db (fun () -> account_delete_classified db a1)

let control_account_init db =
  with_db_lock db (fun () -> control_account_init db)

let control_account_all db =
  with_db_lock db (fun () -> control_account_all db)

let control_account_all_classified db =
  with_db_lock db (fun () -> control_account_all_classified db)

let control_account_get db a1 a2 =
  with_db_lock db (fun () -> control_account_get db a1 a2)

let control_account_get_classified db a1 a2 =
  with_db_lock db (fun () -> control_account_get_classified db a1 a2)

let control_account_list db =
  with_db_lock db (fun () -> control_account_list db)

let control_account_list_classified db =
  with_db_lock db (fun () -> control_account_list_classified db)

let control_account_insert db a1 =
  with_db_lock db (fun () -> control_account_insert db a1)

let control_account_insert_classified db a1 =
  with_db_lock db (fun () -> control_account_insert_classified db a1)

let control_account_upsert db a1 =
  with_db_lock db (fun () -> control_account_upsert db a1)

let control_account_upsert_classified db a1 =
  with_db_lock db (fun () -> control_account_upsert_classified db a1)

let control_account_set_active db a1 a2 =
  with_db_lock db (fun () -> control_account_set_active db a1 a2)

let control_account_set_active_classified db a1 a2 =
  with_db_lock db (fun () ->
      control_account_set_active_classified db a1 a2)

let control_account_delete db a1 a2 =
  with_db_lock db (fun () -> control_account_delete db a1 a2)

let control_account_delete_classified db a1 a2 =
  with_db_lock db (fun () -> control_account_delete_classified db a1 a2)

let event_init db =
  with_db_lock db (fun () -> event_init db)

let event_all db =
  with_db_lock db (fun () -> event_all db)

let event_all_classified db =
  with_db_lock db (fun () -> event_all_classified db)

let event_get db a1 =
  with_db_lock db (fun () -> event_get db a1)

let event_get_classified db a1 =
  with_db_lock db (fun () -> event_get_classified db a1)

let event_list_aggregate db a1 =
  with_db_lock db (fun () -> event_list_aggregate db a1)

let event_list_aggregate_classified db a1 =
  with_db_lock db (fun () -> event_list_aggregate_classified db a1)

let event_insert db a1 =
  with_db_lock db (fun () -> event_insert db a1)

(* Phase 103: event/session_asset write classified twins
   take the same per-db lock as their plain forms. *)
let event_insert_classified db a1 =
  with_db_lock db (fun () -> event_insert_classified db a1)

let event_delete db a1 =
  with_db_lock db (fun () -> event_delete db a1)

let event_delete_classified db a1 =
  with_db_lock db (fun () -> event_delete_classified db a1)

let event_delete_aggregate db a1 =
  with_db_lock db (fun () -> event_delete_aggregate db a1)

let event_delete_aggregate_classified db a1 =
  with_db_lock db (fun () -> event_delete_aggregate_classified db a1)

let event_delete_all db =
  with_db_lock db (fun () -> event_delete_all db)

let event_delete_all_classified db =
  with_db_lock db (fun () -> event_delete_all_classified db)

let session_asset_init db =
  with_db_lock db (fun () -> session_asset_init db)

let session_asset_all db =
  with_db_lock db (fun () -> session_asset_all db)

let session_asset_all_classified db =
  with_db_lock db (fun () -> session_asset_all_classified db)

let session_asset_get db a1 =
  with_db_lock db (fun () -> session_asset_get db a1)

let session_asset_get_classified db a1 =
  with_db_lock db (fun () -> session_asset_get_classified db a1)

let session_asset_list_session db a1 =
  with_db_lock db (fun () -> session_asset_list_session db a1)

let session_asset_list_session_classified db a1 =
  with_db_lock db (fun () -> session_asset_list_session_classified db a1)

let session_asset_put db a1 =
  with_db_lock db (fun () -> session_asset_put db a1)

let session_asset_put_classified db a1 =
  with_db_lock db (fun () -> session_asset_put_classified db a1)

let session_asset_delete db a1 =
  with_db_lock db (fun () -> session_asset_delete db a1)

let session_asset_delete_classified db a1 =
  with_db_lock db (fun () -> session_asset_delete_classified db a1)

let session_asset_delete_session db a1 =
  with_db_lock db (fun () -> session_asset_delete_session db a1)

let session_asset_delete_session_classified db a1 =
  with_db_lock db (fun () -> session_asset_delete_session_classified db a1)

let session_asset_delete_message db a1 =
  with_db_lock db (fun () -> session_asset_delete_message db a1)

let session_asset_delete_message_classified db a1 =
  with_db_lock db (fun () -> session_asset_delete_message_classified db a1)

let session_asset_clear_blob db a1 =
  with_db_lock db (fun () -> session_asset_clear_blob db a1)

let session_asset_clear_blob_classified db a1 =
  with_db_lock db (fun () -> session_asset_clear_blob_classified db a1)

let p15_init db a1 a2 =
  with_db_lock db (fun () -> p15_init db a1 a2)

let p15_all db a1 a2 =
  with_db_lock db (fun () -> p15_all db a1 a2)

let p15_all_classified db a1 a2 =
  with_db_lock db (fun () -> p15_all_classified db a1 a2)

let p15_put db a1 a2 a3 =
  with_db_lock db (fun () -> p15_put db a1 a2 a3)

let p15_put_classified db a1 a2 a3 =
  with_db_lock db (fun () -> p15_put_classified db a1 a2 a3)

let p15_insert db a1 a2 a3 a4 =
  with_db_lock db (fun () -> p15_insert db a1 a2 a3 a4)

let p15_insert_classified db a1 a2 a3 a4 =
  with_db_lock db (fun () -> p15_insert_classified db a1 a2 a3 a4)

let p15_delete db a1 a2 =
  with_db_lock db (fun () -> p15_delete db a1 a2)

let p15_delete_classified db a1 a2 =
  with_db_lock db (fun () -> p15_delete_classified db a1 a2)

let artifact_init db =
  with_db_lock db (fun () -> artifact_init db)

let artifact_all db =
  with_db_lock db (fun () -> artifact_all db)

let artifact_all_classified db =
  with_db_lock db (fun () -> artifact_all_classified db)

let artifact_get db a1 =
  with_db_lock db (fun () -> artifact_get db a1)

let artifact_get_classified db a1 =
  with_db_lock db (fun () -> artifact_get_classified db a1)

let artifact_list db =
  with_db_lock db (fun () -> artifact_list db)

let artifact_list_classified db =
  with_db_lock db (fun () -> artifact_list_classified db)

(* Phase 105: p15 domain-write classified twins take the
   same per-db lock as their plain forms. *)
let artifact_put db a1 =
  with_db_lock db (fun () -> artifact_put db a1)

let artifact_put_classified db a1 =
  with_db_lock db (fun () -> artifact_put_classified db a1)

let artifact_delete db a1 =
  with_db_lock db (fun () -> artifact_delete db a1)

let artifact_delete_classified db a1 =
  with_db_lock db (fun () -> artifact_delete_classified db a1)

let automation_init db =
  with_db_lock db (fun () -> automation_init db)

let automation_all db =
  with_db_lock db (fun () -> automation_all db)

let automation_all_classified db =
  with_db_lock db (fun () -> automation_all_classified db)

let automation_get db a1 =
  with_db_lock db (fun () -> automation_get db a1)

let automation_get_classified db a1 =
  with_db_lock db (fun () -> automation_get_classified db a1)

let automation_list db =
  with_db_lock db (fun () -> automation_list db)

let automation_list_classified db =
  with_db_lock db (fun () -> automation_list_classified db)

let automation_put db a1 =
  with_db_lock db (fun () -> automation_put db a1)

let automation_put_classified db a1 =
  with_db_lock db (fun () -> automation_put_classified db a1)

let automation_delete db a1 =
  with_db_lock db (fun () -> automation_delete db a1)

let automation_delete_classified db a1 =
  with_db_lock db (fun () -> automation_delete_classified db a1)

let blob_init db =
  with_db_lock db (fun () -> blob_init db)

let blob_all db =
  with_db_lock db (fun () -> blob_all db)

let blob_all_classified db =
  with_db_lock db (fun () -> blob_all_classified db)

let blob_get db a1 =
  with_db_lock db (fun () -> blob_get db a1)

let blob_get_classified db a1 =
  with_db_lock db (fun () -> blob_get_classified db a1)

let blob_list db =
  with_db_lock db (fun () -> blob_list db)

let blob_list_classified db =
  with_db_lock db (fun () -> blob_list_classified db)

let blob_put db a1 =
  with_db_lock db (fun () -> blob_put db a1)

let blob_put_classified db a1 =
  with_db_lock db (fun () -> blob_put_classified db a1)

let blob_delete db a1 =
  with_db_lock db (fun () -> blob_delete db a1)

let blob_delete_classified db a1 =
  with_db_lock db (fun () -> blob_delete_classified db a1)

let blob_ref_init db =
  with_db_lock db (fun () -> blob_ref_init db)

let blob_ref_all db =
  with_db_lock db (fun () -> blob_ref_all db)

let blob_ref_all_classified db =
  with_db_lock db (fun () -> blob_ref_all_classified db)

let blob_ref_list_session db a1 =
  with_db_lock db (fun () -> blob_ref_list_session db a1)

let blob_ref_list_session_classified db a1 =
  with_db_lock db (fun () -> blob_ref_list_session_classified db a1)

let blob_ref_put db a1 =
  with_db_lock db (fun () -> blob_ref_put db a1)

let blob_ref_put_classified db a1 =
  with_db_lock db (fun () -> blob_ref_put_classified db a1)

let blob_ref_delete db a1 a2 a3 =
  with_db_lock db (fun () -> blob_ref_delete db a1 a2 a3)

let blob_ref_delete_classified db a1 a2 a3 =
  with_db_lock db (fun () -> blob_ref_delete_classified db a1 a2 a3)

let blob_ref_delete_session db a1 =
  with_db_lock db (fun () -> blob_ref_delete_session db a1)

let blob_ref_delete_session_classified db a1 =
  with_db_lock db (fun () -> blob_ref_delete_session_classified db a1)

let blob_ref_delete_hash db a1 =
  with_db_lock db (fun () -> blob_ref_delete_hash db a1)

let blob_ref_delete_hash_classified db a1 =
  with_db_lock db (fun () -> blob_ref_delete_hash_classified db a1)

let blob_v2_init db =
  with_db_lock db (fun () -> blob_v2_init db)

let blob_v2_all db =
  with_db_lock db (fun () -> blob_v2_all db)

let blob_v2_all_classified db =
  with_db_lock db (fun () -> blob_v2_all_classified db)

let blob_v2_get db a1 =
  with_db_lock db (fun () -> blob_v2_get db a1)

let blob_v2_get_classified db a1 =
  with_db_lock db (fun () -> blob_v2_get_classified db a1)

let blob_v2_list db =
  with_db_lock db (fun () -> blob_v2_list db)

let blob_v2_list_classified db =
  with_db_lock db (fun () -> blob_v2_list_classified db)

let blob_v2_insert db a1 =
  with_db_lock db (fun () -> blob_v2_insert db a1)

let blob_v2_insert_classified db a1 =
  with_db_lock db (fun () -> blob_v2_insert_classified db a1)

let blob_v2_put db a1 =
  with_db_lock db (fun () -> blob_v2_put db a1)

let blob_v2_put_classified db a1 =
  with_db_lock db (fun () -> blob_v2_put_classified db a1)

let blob_v2_update db a1 ~name ~metadata ~updated =
  with_db_lock db (fun () -> blob_v2_update db a1 ~name ~metadata ~updated)

let blob_v2_update_classified db a1 ~name ~metadata ~updated =
  with_db_lock db
    (fun () -> blob_v2_update_classified db a1 ~name ~metadata ~updated)

let blob_v2_delete db a1 =
  with_db_lock db (fun () -> blob_v2_delete db a1)

let blob_v2_delete_classified db a1 =
  with_db_lock db (fun () -> blob_v2_delete_classified db a1)

let blob_v2_hash_exists db a1 =
  with_db_lock db (fun () -> blob_v2_hash_exists db a1)

let blob_v2_hash_exists_classified db a1 =
  with_db_lock db (fun () -> blob_v2_hash_exists_classified db a1)

let blob_ref_v2_init db =
  with_db_lock db (fun () -> blob_ref_v2_init db)

let blob_ref_v2_all db =
  with_db_lock db (fun () -> blob_ref_v2_all db)

let blob_ref_v2_all_classified db =
  with_db_lock db (fun () -> blob_ref_v2_all_classified db)

let blob_ref_v2_list_session db a1 =
  with_db_lock db (fun () -> blob_ref_v2_list_session db a1)

let blob_ref_v2_list_session_classified db a1 =
  with_db_lock db (fun () -> blob_ref_v2_list_session_classified db a1)

let blob_ref_v2_exists_blob db a1 =
  with_db_lock db (fun () -> blob_ref_v2_exists_blob db a1)

let blob_ref_v2_exists_blob_classified db a1 =
  with_db_lock db (fun () -> blob_ref_v2_exists_blob_classified db a1)

let blob_ref_v2_put db a1 =
  with_db_lock db (fun () -> blob_ref_v2_put db a1)

let blob_ref_v2_put_classified db a1 =
  with_db_lock db (fun () -> blob_ref_v2_put_classified db a1)

let blob_ref_v2_delete db a1 a2 a3 =
  with_db_lock db (fun () -> blob_ref_v2_delete db a1 a2 a3)

let blob_ref_v2_delete_classified db a1 a2 a3 =
  with_db_lock db (fun () -> blob_ref_v2_delete_classified db a1 a2 a3)

let blob_ref_v2_delete_session db a1 =
  with_db_lock db (fun () -> blob_ref_v2_delete_session db a1)

let blob_ref_v2_delete_session_classified db a1 =
  with_db_lock db (fun () -> blob_ref_v2_delete_session_classified db a1)

let blob_ref_v2_delete_blob db a1 =
  with_db_lock db (fun () -> blob_ref_v2_delete_blob db a1)

let blob_ref_v2_delete_blob_classified db a1 =
  with_db_lock db (fun () -> blob_ref_v2_delete_blob_classified db a1)

let codemode_repl_blob_init db =
  with_db_lock db (fun () -> codemode_repl_blob_init db)

let codemode_repl_blob_all db =
  with_db_lock db (fun () -> codemode_repl_blob_all db)

let codemode_repl_blob_all_classified db =
  with_db_lock db (fun () -> codemode_repl_blob_all_classified db)

let codemode_repl_blob_get db a1 =
  with_db_lock db (fun () -> codemode_repl_blob_get db a1)

let codemode_repl_blob_get_classified db a1 =
  with_db_lock db (fun () -> codemode_repl_blob_get_classified db a1)

let codemode_repl_blob_list db =
  with_db_lock db (fun () -> codemode_repl_blob_list db)

let codemode_repl_blob_list_classified db =
  with_db_lock db (fun () -> codemode_repl_blob_list_classified db)

let codemode_repl_blob_put db a1 =
  with_db_lock db (fun () -> codemode_repl_blob_put db a1)

let codemode_repl_blob_put_classified db a1 =
  with_db_lock db (fun () -> codemode_repl_blob_put_classified db a1)

let codemode_repl_blob_delete db a1 =
  with_db_lock db (fun () -> codemode_repl_blob_delete db a1)

let codemode_repl_blob_delete_classified db a1 =
  with_db_lock db (fun () -> codemode_repl_blob_delete_classified db a1)

let codemode_repl_blob_ref_init db =
  with_db_lock db (fun () -> codemode_repl_blob_ref_init db)

let codemode_repl_blob_ref_all db =
  with_db_lock db (fun () -> codemode_repl_blob_ref_all db)

let codemode_repl_blob_ref_all_classified db =
  with_db_lock db (fun () -> codemode_repl_blob_ref_all_classified db)

let codemode_repl_blob_ref_list_session db a1 =
  with_db_lock db (fun () -> codemode_repl_blob_ref_list_session db a1)

let codemode_repl_blob_ref_list_session_classified db a1 =
  with_db_lock db (fun () -> codemode_repl_blob_ref_list_session_classified db a1)

let codemode_repl_blob_ref_put db a1 =
  with_db_lock db (fun () -> codemode_repl_blob_ref_put db a1)

let codemode_repl_blob_ref_put_classified db a1 =
  with_db_lock db (fun () -> codemode_repl_blob_ref_put_classified db a1)

let codemode_repl_blob_ref_delete_session db a1 =
  with_db_lock db (fun () -> codemode_repl_blob_ref_delete_session db a1)

let codemode_repl_blob_ref_delete_session_classified db a1 =
  with_db_lock db (fun () -> codemode_repl_blob_ref_delete_session_classified db a1)

let codemode_repl_blob_ref_copy_session db ~source_id ~target_id =
  with_db_lock db (fun () -> codemode_repl_blob_ref_copy_session db ~source_id ~target_id)

let codemode_repl_blob_ref_copy_session_classified db ~source_id ~target_id =
  with_db_lock db (fun () -> codemode_repl_blob_ref_copy_session_classified db ~source_id ~target_id)

let codemode_repl_blob_delete_unreferenced db =
  with_db_lock db (fun () -> codemode_repl_blob_delete_unreferenced db)

let codemode_repl_blob_delete_unreferenced_classified db =
  with_db_lock db (fun () -> codemode_repl_blob_delete_unreferenced_classified db)

let codemode_repl_session_init db =
  with_db_lock db (fun () -> codemode_repl_session_init db)

let codemode_repl_session_all db =
  with_db_lock db (fun () -> codemode_repl_session_all db)

let codemode_repl_session_all_classified db =
  with_db_lock db (fun () -> codemode_repl_session_all_classified db)

let codemode_repl_session_get db a1 =
  with_db_lock db (fun () -> codemode_repl_session_get db a1)

let codemode_repl_session_get_classified db a1 =
  with_db_lock db (fun () -> codemode_repl_session_get_classified db a1)

let codemode_repl_session_list db =
  with_db_lock db (fun () -> codemode_repl_session_list db)

let codemode_repl_session_list_classified db =
  with_db_lock db (fun () -> codemode_repl_session_list_classified db)

let codemode_repl_session_commit db a1 =
  with_db_lock db (fun () -> codemode_repl_session_commit db a1)

let codemode_repl_session_commit_classified db a1 =
  with_db_lock db (fun () -> codemode_repl_session_commit_classified db a1)

let codemode_repl_session_put db a1 =
  with_db_lock db (fun () -> codemode_repl_session_put db a1)

let codemode_repl_session_put_classified db a1 =
  with_db_lock db (fun () -> codemode_repl_session_put_classified db a1)

let codemode_repl_session_delete db a1 =
  with_db_lock db (fun () -> codemode_repl_session_delete db a1)

let codemode_repl_session_delete_classified db a1 =
  with_db_lock db (fun () -> codemode_repl_session_delete_classified db a1)

let session_part_init db =
  with_db_lock db (fun () -> session_part_init db)

let session_part_all db =
  with_db_lock db (fun () -> session_part_all db)

let session_part_all_classified db =
  with_db_lock db (fun () -> session_part_all_classified db)

let session_part_count db =
  with_db_lock db (fun () -> session_part_count db)

let session_part_count_classified db =
  with_db_lock db (fun () -> session_part_count_classified db)

let session_part_get db a1 a2 =
  with_db_lock db (fun () -> session_part_get db a1 a2)

let session_part_get_classified db a1 a2 =
  with_db_lock db (fun () -> session_part_get_classified db a1 a2)

let session_part_list_message db a1 =
  with_db_lock db (fun () -> session_part_list_message db a1)

let session_part_list_message_classified db a1 =
  with_db_lock db (fun () -> session_part_list_message_classified db a1)

let session_part_list_session db a1 =
  with_db_lock db (fun () -> session_part_list_session db a1)

let session_part_list_session_classified db a1 =
  with_db_lock db (fun () -> session_part_list_session_classified db a1)

let session_part_list db =
  with_db_lock db (fun () -> session_part_list db)

let session_part_list_classified db =
  with_db_lock db (fun () -> session_part_list_classified db)

let session_part_insert db a1 =
  with_db_lock db (fun () -> session_part_insert db a1)

let session_part_insert_classified db a1 =
  with_db_lock db (fun () -> session_part_insert_classified db a1)

let session_part_insert_unchecked db a1 =
  with_db_lock db (fun () -> session_part_insert_unchecked db a1)

let session_part_insert_unchecked_classified db a1 =
  with_db_lock db (fun () -> session_part_insert_unchecked_classified db a1)

let session_part_put db a1 =
  with_db_lock db (fun () -> session_part_put db a1)

let session_part_put_classified db a1 =
  with_db_lock db (fun () -> session_part_put_classified db a1)

let session_part_delete db a1 a2 =
  with_db_lock db (fun () -> session_part_delete db a1 a2)

let session_part_delete_classified db a1 a2 =
  with_db_lock db (fun () -> session_part_delete_classified db a1 a2)

let session_part_delete_message db a1 =
  with_db_lock db (fun () -> session_part_delete_message db a1)

let session_part_delete_message_classified db a1 =
  with_db_lock db (fun () -> session_part_delete_message_classified db a1)

let session_part_delete_session db a1 =
  with_db_lock db (fun () -> session_part_delete_session db a1)

let session_part_delete_session_classified db a1 =
  with_db_lock db (fun () -> session_part_delete_session_classified db a1)

let session_part_replace_message db ~message_id a2 =
  with_db_lock db (fun () -> session_part_replace_message db ~message_id a2)

let session_part_replace_message_classified db ~message_id a2 =
  with_db_lock db
    (fun () -> session_part_replace_message_classified db ~message_id a2)

let credential_init db =
  with_db_lock db (fun () -> credential_init db)

let credential_all db =
  with_db_lock db (fun () -> credential_all db)

let credential_all_classified db =
  with_db_lock db (fun () -> credential_all_classified db)

let credential_get db a1 =
  with_db_lock db (fun () -> credential_get db a1)

let credential_get_classified db a1 =
  with_db_lock db (fun () -> credential_get_classified db a1)

let credential_list_integration db a1 =
  with_db_lock db (fun () -> credential_list_integration db a1)

let credential_list_integration_classified db a1 =
  with_db_lock db (fun () -> credential_list_integration_classified db a1)

let credential_put db a1 =
  with_db_lock db (fun () -> credential_put db a1)

let credential_put_classified db a1 =
  with_db_lock db (fun () -> credential_put_classified db a1)

let credential_delete db a1 =
  with_db_lock db (fun () -> credential_delete db a1)

let credential_delete_classified db a1 =
  with_db_lock db (fun () -> credential_delete_classified db a1)

let env_secret_init db =
  with_db_lock db (fun () -> env_secret_init db)

let env_secret_all db =
  with_db_lock db (fun () -> env_secret_all db)

let env_secret_all_classified db =
  with_db_lock db (fun () -> env_secret_all_classified db)

let env_secret_get_key db a1 a2 =
  with_db_lock db (fun () -> env_secret_get_key db a1 a2)

let env_secret_get_key_classified db a1 a2 =
  with_db_lock db (fun () -> env_secret_get_key_classified db a1 a2)

let env_secret_put db a1 =
  with_db_lock db (fun () -> env_secret_put db a1)

let env_secret_put_classified db a1 =
  with_db_lock db (fun () -> env_secret_put_classified db a1)

let env_secret_delete db a1 a2 =
  with_db_lock db (fun () -> env_secret_delete db a1 a2)

let env_secret_delete_classified db a1 a2 =
  with_db_lock db (fun () -> env_secret_delete_classified db a1 a2)

let env_secret_delete_project db a1 =
  with_db_lock db (fun () -> env_secret_delete_project db a1)

let env_secret_delete_project_classified db a1 =
  with_db_lock db (fun () -> env_secret_delete_project_classified db a1)

let fk_project db a1 a2 =
  with_db_lock db (fun () -> fk_project db a1 a2)

let fk_session db a1 a2 =
  with_db_lock db (fun () -> fk_session db a1 a2)

let fk_message db a1 a2 =
  with_db_lock db (fun () -> fk_message db a1 a2)

let fk_blob db a1 a2 =
  with_db_lock db (fun () -> fk_blob db a1 a2)

let fk_blob_v2 db a1 a2 =
  with_db_lock db (fun () -> fk_blob_v2 db a1 a2)

let fk_event_sequence db a1 =
  with_db_lock db (fun () -> fk_event_sequence db a1)

let fk_account db a1 =
  with_db_lock db (fun () -> fk_account db a1)

let table_columns db a1 =
  with_db_lock db (fun () -> table_columns db a1)

let table_names db =
  with_db_lock db (fun () -> table_names db)

let table_row_count db a1 =
  with_db_lock db (fun () -> table_row_count db a1)

let import_rows db a1 a2 =
  with_db_lock db (fun () -> import_rows db a1 a2)

let header_payload db =
  with_db_lock db (fun () -> header_payload db)

let snapshot_plan db =
  with_db_lock db (fun () -> snapshot_plan db)

let apply_op db a1 =
  with_db_lock db (fun () -> apply_op db a1)

let apply_single_op db a1 =
  with_db_lock db (fun () -> apply_single_op db a1)

let create_index db a1 a2 =
  with_db_lock db (fun () -> create_index db a1 a2)

let declared_indexes db =
  with_db_lock db (fun () -> declared_indexes db)

let find_index db a1 a2 =
  with_db_lock db (fun () -> find_index db a1 a2)

let init_domain_indexes db =
  with_db_lock db (fun () -> init_domain_indexes db)

let base_fd db a1 =
  with_db_lock db (fun () -> base_fd db a1)

let ensure_read_buf db a1 =
  with_db_lock db (fun () -> ensure_read_buf db a1)

let sorted_descriptor db a1 a2 a3 a4 =
  with_db_lock db (fun () -> sorted_descriptor db a1 a2 a3 a4)

let bulk_fill_arena db a1 a2 a3 =
  with_db_lock db (fun () -> bulk_fill_arena db a1 a2 a3)

let block_view_for_probe db a1 a2 a3 a4 =
  with_db_lock db (fun () -> block_view_for_probe db a1 a2 a3 a4)

let index_cache db a1 a2 a3 =
  with_db_lock db (fun () -> index_cache db a1 a2 a3)

let index_cache_classified db a1 a2 a3 =
  with_db_lock db (fun () -> index_cache_classified db a1 a2 a3)

let index_cache_built db a1 a2 =
  with_db_lock db (fun () -> index_cache_built db a1 a2)

let index_cache_streamed_bytes db a1 a2 =
  with_db_lock db (fun () -> index_cache_streamed_bytes db a1 a2)

let index_blocks_cached db a1 a2 =
  with_db_lock db (fun () -> index_blocks_cached db a1 a2)

let prefetch_index db a1 a2 =
  with_db_lock db (fun () -> prefetch_index db a1 a2)

let prefetch_index_classified db a1 a2 =
  with_db_lock db (fun () -> prefetch_index_classified db a1 a2)

let index_entries_for_key db a1 a2 a3 a4 =
  with_db_lock db (fun () -> index_entries_for_key db a1 a2 a3 a4)

let index_entries_for_key_classified db a1 a2 a3 a4 =
  with_db_lock db (fun () -> index_entries_for_key_classified db a1 a2 a3 a4)

let batch_probe_emit db a1 a2 a3 a4 =
  with_db_lock db (fun () -> batch_probe_emit db a1 a2 a3 a4)

let batch_probe_emit_classified db a1 a2 a3 a4 =
  with_db_lock db (fun () -> batch_probe_emit_classified db a1 a2 a3 a4)

let snap_fd_for db a1 =
  with_db_lock db (fun () -> snap_fd_for db a1)

let packed_segment_of db a1 a2 a3 =
  with_db_lock db (fun () -> packed_segment_of db a1 a2 a3)

let cached_chunk db a1 a2 =
  with_db_lock db (fun () -> cached_chunk db a1 a2)

let verified_chunk db a1 a2 a3 =
  with_db_lock db (fun () -> verified_chunk db a1 a2 a3)

let fetch_packed_row db a1 a2 a3 a4 a5 a6 =
  with_db_lock db (fun () -> fetch_packed_row db a1 a2 a3 a4 a5 a6)

let retain_verified_chunk db a1 a2 a3 a4 a5 =
  with_db_lock db (fun () -> retain_verified_chunk db a1 a2 a3 a4 a5)

let fetch_packed_batch db a1 a2 a3 a4 a5 a6 a7 a8 a9 a10 =
  with_db_lock db (fun () -> fetch_packed_batch db a1 a2 a3 a4 a5 a6 a7 a8 a9 a10)

let entry_row_fd db a1 a2 a3 a4 a5 =
  with_db_lock db (fun () -> entry_row_fd db a1 a2 a3 a4 a5)

let entry_row db a1 a2 a3 a4 =
  with_db_lock db (fun () -> entry_row db a1 a2 a3 a4)

let rows_of_entries_small db a1 a2 a3 a4 =
  with_db_lock db (fun () -> rows_of_entries_small db a1 a2 a3 a4)

let rows_of_entries db a1 a2 a3 a4 =
  with_db_lock db (fun () -> rows_of_entries db a1 a2 a3 a4)

let lookup_by_sorted_fast db a1 a2 a3 a4 =
  with_db_lock db (fun () -> lookup_by_sorted_fast db a1 a2 a3 a4)

let lookup_by db a1 a2 a3 =
  with_db_lock db (fun () -> lookup_by db a1 a2 a3)

let lookup_by_classified db a1 a2 a3 =
  with_db_lock db (fun () -> lookup_by_classified db a1 a2 a3)

let row_serialized_len db a1 =
  with_db_lock db (fun () -> row_serialized_len db a1)

let row_meta_of_entry db a1 a2 a3 a4 =
  with_db_lock db (fun () -> row_meta_of_entry db a1 a2 a3 a4)

let lookup_meta_entries db a1 a2 a3 a4 a5 =
  with_db_lock db (fun () -> lookup_meta_entries db a1 a2 a3 a4 a5)

let lookup_meta_entries_classified db a1 a2 a3 a4 a5 =
  with_db_lock db (fun () -> lookup_meta_entries_classified db a1 a2 a3 a4 a5)

let lookup_meta_by db a1 a2 a3 =
  with_db_lock db (fun () -> lookup_meta_by db a1 a2 a3)

let lookup_meta_by_classified db a1 a2 a3 =
  with_db_lock db (fun () -> lookup_meta_by_classified db a1 a2 a3)

let row_metas_of_entries db a1 a2 a3 a4 =
  with_db_lock db (fun () -> row_metas_of_entries db a1 a2 a3 a4)

let lookup_many_meta_by db a1 a2 a3 =
  with_db_lock db (fun () -> lookup_many_meta_by db a1 a2 a3)

let lookup_many_meta_by_classified db a1 a2 a3 =
  with_db_lock db (fun () -> lookup_many_meta_by_classified db a1 a2 a3)

let fetch_snap_batch db a1 a2 a3 a4 a5 a6 a7 a8 a9 a10 a11 a12 a13 a14 =
  with_db_lock db (fun () -> fetch_snap_batch db a1 a2 a3 a4 a5 a6 a7 a8 a9 a10 a11 a12 a13 a14)

let lookup_many_by db a1 a2 a3 =
  with_db_lock db (fun () -> lookup_many_by db a1 a2 a3)

let lookup_many_by_classified db a1 a2 a3 =
  with_db_lock db (fun () -> lookup_many_by_classified db a1 a2 a3)

let keyed_prepare db a1 a2 ~validate_fk a4 =
  with_db_lock db (fun () -> keyed_prepare db a1 a2 ~validate_fk a4)

let keyed_prepare_classified db a1 a2 ~validate_fk a4 =
  with_db_lock db (fun () -> keyed_prepare_classified db a1 a2 ~validate_fk a4)

let keyed_maintain_caches db a1 a2 =
  with_db_lock db (fun () -> keyed_maintain_caches db a1 a2)

let keyed_apply db a1 a2 a3 =
  with_db_lock db (fun () -> keyed_apply db a1 a2 a3)

let keyed_batch db a1 a2 ~journal_it a4 =
  with_db_lock db (fun () -> keyed_batch db a1 a2 ~journal_it a4)

let keyed_batch_classified db a1 a2 ~journal_it a4 =
  with_db_lock db (fun () -> keyed_batch_classified db a1 a2 ~journal_it a4)

let update_many_by_key db a1 a2 a3 =
  with_db_lock db (fun () -> update_many_by_key db a1 a2 a3)

let update_many_by_key_classified db a1 a2 a3 =
  with_db_lock db (fun () -> update_many_by_key_classified db a1 a2 a3)

let update_by_key db a1 a2 a3 a4 =
  with_db_lock db (fun () -> update_by_key db a1 a2 a3 a4)

let update_by_key_classified db a1 a2 a3 a4 =
  with_db_lock db (fun () -> update_by_key_classified db a1 a2 a3 a4)

let delete_many_by_key db a1 a2 a3 =
  with_db_lock db (fun () -> delete_many_by_key db a1 a2 a3)

let delete_many_by_key_classified db a1 a2 a3 =
  with_db_lock db (fun () -> delete_many_by_key_classified db a1 a2 a3)

let delete_by_key db a1 a2 a3 =
  with_db_lock db (fun () -> delete_by_key db a1 a2 a3)

let delete_by_key_classified db a1 a2 a3 =
  with_db_lock db (fun () -> delete_by_key_classified db a1 a2 a3)

let row_hash_for db a1 =
  with_db_lock db (fun () -> row_hash_for db a1)

let verified_segment_payload db a1 a2 =
  with_db_lock db (fun () -> verified_segment_payload db a1 a2)

let packed_bulk_load db a1 a2 a3 =
  with_db_lock db (fun () -> packed_bulk_load db a1 a2 a3)

let packed_row_hash_state db a1 a2 a3 a4 a5 =
  with_db_lock db (fun () -> packed_row_hash_state db a1 a2 a3 a4 a5)

let packed_row_hash_fd db a1 a2 a3 a4 =
  with_db_lock db (fun () -> packed_row_hash_fd db a1 a2 a3 a4)

let entry_hash db a1 a2 a3 a4 =
  with_db_lock db (fun () -> entry_hash db a1 a2 a3 a4)

let entry_hash_fd db a1 a2 a3 a4 a5 =
  with_db_lock db (fun () -> entry_hash_fd db a1 a2 a3 a4 a5)

let entry_hash_state db a1 a2 a3 a4 a5 a6 =
  with_db_lock db (fun () -> entry_hash_state db a1 a2 a3 a4 a5 a6)

let packed_row_equals_state db a1 a2 a3 a4 a5 a6 a7 =
  with_db_lock db (fun () -> packed_row_equals_state db a1 a2 a3 a4 a5 a6 a7)

let existing_key_hashes db a1 a2 a3 =
  with_db_lock db (fun () -> existing_key_hashes db a1 a2 a3)

let sync_rows_gen db a1 a2 a3 ~full =
  with_db_lock db (fun () -> sync_rows_gen db a1 a2 a3 ~full)

let sync_rows_gen_classified db a1 a2 a3 ~full =
  with_db_lock db (fun () -> sync_rows_gen_classified db a1 a2 a3 ~full)

let sync_rows db a1 a2 a3 =
  with_db_lock db (fun () -> sync_rows db a1 a2 a3)

let sync_rows_classified db a1 a2 a3 =
  with_db_lock db (fun () -> sync_rows_classified db a1 a2 a3)

let upsert_changed_rows db a1 a2 a3 =
  with_db_lock db (fun () -> upsert_changed_rows db a1 a2 a3)

let upsert_changed_rows_classified db a1 a2 a3 =
  with_db_lock db (fun () -> upsert_changed_rows_classified db a1 a2 a3)

let sync_row_hash db a1 =
  with_db_lock db (fun () -> sync_row_hash db a1)

let existing_key_hash_arrays db a1 a2 a3 =
  with_db_lock db (fun () -> existing_key_hash_arrays db a1 a2 a3)

let list_key_hashes db a1 a2 =
  with_db_lock db (fun () -> list_key_hashes db a1 a2)

let list_key_hashes_classified db a1 a2 =
  with_db_lock db (fun () -> list_key_hashes_classified db a1 a2)

let sync_hashes db a1 a2 a3 =
  with_db_lock db (fun () -> sync_hashes db a1 a2 a3)

let sync_hashes_classified db a1 a2 a3 =
  with_db_lock db (fun () -> sync_hashes_classified db a1 a2 a3)

let table_overlay_count db a1 =
  with_db_lock db (fun () -> table_overlay_count db a1)

let keyed_fast_ready db a1 a2 =
  with_db_lock db (fun () -> keyed_fast_ready db a1 a2)

let clear_journal db =
  with_db_lock db (fun () -> clear_journal db)

let save_snapshot db a1 =
  with_db_lock db (fun () -> save_snapshot db a1)

let save_append_inner db a1 =
  with_db_lock db (fun () -> save_append_inner db a1)

let save_append db a1 =
  with_db_lock db (fun () -> save_append db a1)

let journal_stats db =
  with_db_lock db (fun () -> journal_stats db)

let journal_totals db =
  with_db_lock db (fun () -> journal_totals db)

let last_append_streamed_bytes db =
  with_db_lock db (fun () -> last_append_streamed_bytes db)

let load_journal_streamed_bytes db =
  with_db_lock db (fun () -> load_journal_streamed_bytes db)

let load_directory_streamed_bytes db =
  with_db_lock db (fun () -> load_directory_streamed_bytes db)

let sync_segment_inplace_compare_bytes db =
  with_db_lock db
    (fun () -> sync_segment_inplace_compare_bytes db)

let compaction_due db =
  with_db_lock db (fun () -> compaction_due db)

let compaction_pending db =
  with_db_lock db (fun () -> compaction_pending db)

let last_compaction_stats db =
  with_db_lock db (fun () -> last_compaction_stats db)

let set_journal_compaction db ~max_frames ~max_bytes =
  with_db_lock db (fun () -> set_journal_compaction db ~max_frames ~max_bytes)

let journal_compaction_thresholds db =
  with_db_lock db (fun () -> journal_compaction_thresholds db)

let appendable_base db a1 =
  with_db_lock db (fun () -> appendable_base db a1)

let save_classified db a1 =
  with_db_lock db (fun () -> save_classified db a1)

let save db a1 =
  with_db_lock db (fun () -> save db a1)

let compact_classified db a1 =
  with_db_lock db (fun () -> compact_classified db a1)

let compact db a1 =
  with_db_lock db (fun () -> compact db a1)

(* Phase 161: dump_db is db-first and takes the same
   per-db lock; dump_file / import_dump /
   import_dump_file work on paths / text, not a shared
   db value. *)
let dump_db db =
  with_db_lock db (fun () -> dump_db db)

(* Phase 162: backup_db is db-first and takes the same
   per-db lock; backup_file / backup_rotate work on
   paths, not a shared db value. *)
let backup_db db a1 =
  with_db_lock db (fun () -> backup_db db a1)

let reconcile_schema db =
  with_db_lock db (fun () -> reconcile_schema db)

let migration_step db a1 =
  with_db_lock db (fun () -> migration_step db a1)

let schema_version db =
  with_db_lock db (fun () -> schema_version db)

let migrate_file db a1 a2 =
  with_db_lock db (fun () -> migrate_file db a1 a2)

(* Phase 84: closing the cached fd must not race a lazy
   read on another thread using it. *)
let drop_snap_fd db = with_db_lock db (fun () -> drop_snap_fd db)

(* Phase 84: in a fork child, reset the inherited lock
   state first ([with_db_lock] would do it on entry, but
   the snap-fd drop must also happen before any thread
   is spawned; doing both here makes [after_fork] the
   one call a child needs).  In the owning process this
   is the phase-83 no-op, now under the lock. *)
let after_fork db =
  if db.lock_pid <> Unix.getpid () then begin
    db.lock_mutex <- Mutex.create ();
    db.lock_owner <- None;
    db.lock_depth <- 0;
    db.lock_pid <- Unix.getpid ();
    after_fork db
  end
  else with_db_lock db (fun () -> after_fork db)
