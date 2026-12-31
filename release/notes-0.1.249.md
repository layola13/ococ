ococ 0.1.249 (linux-x64, GitHub Actions built)

- Compaction summaries get the copy glyph at the summary end,
  and the sidebar gains a Compaction history section: last 3
  completed compactions, newest first, titled with the
  conversation title + compaction time, click-to-copy, foldable,
  refreshed as soon as an idle compaction settles.
- Mouse drag selection over long transcripts no longer
  re-renders hover hits or metrics per motion event.
- Locking the sidebar docks it and reflows the transcript
  instead of leaving lines clipped at the sidebar edge.
- New /kill-currentsession slash command stops the other
  terminal driving the current session (cooperative stop,
  then TERM with pid-reuse protection) so this terminal can
  continue the conversation.
- Serve parity: stored move payload workspaceID is stripped
  from session.inbox.list responses (PublicRef shape).
