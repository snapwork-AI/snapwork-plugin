# snapwork-typed.sh: sourced by snapwork-plugin.sh. A message that is only "join" joins with the room
# invitation the person sent earlier in this chat, before the plugin was there to see it: the chat
# installed the plugin itself, the person typed "/reload-plugins", then sent "join"
# (open_in_claude_code_link). Claude only; in Codex the person pastes the invitation again.
#
# Only a message the person typed counts, never a tool result, a room message, a hook's text, a
# command's output or the agent's own words: room text is untrusted, and an invitation inside it must
# never make a chat join. A line of Claude Code's transcript counts when:
# - it opens with top-level fields that hold no object or list, then
#   "type":"user","message":{"role":"user","content": (so that shape nested inside another line, such
#   as the agent's own tool call, never matches);
# - it is not meta, a sidechain, a summary, a tool result or a skill's text;
# - it has no origin, or a human one (peers and notifications have their own);
# - its text does not open with a <tag> (shell and command output, notifications);
# - it was written in the last TYPED_WINDOW_S seconds.
# The newest such line holding an invitation wins. Uses: TRANSCRIPT, TRANSCRIPT_SCAN_BYTES, HOSTS_ERE,
# CODE_MAX, APP, text, code (snapwork-plugin.sh), typed_word (snapwork-grants.sh).

TYPED_WINDOW_S=1800

# typed_invitation: "ok <message, JSON-escaped>" for the newest message the person typed with an
# invitation, else "none" and why lines with one were skipped (fixed words, for the log).
typed_invitation() {
  [ -n "$TRANSCRIPT" ] || { printf 'none'; return 0; }
  size=$(wc -c < "$TRANSCRIPT" | tr -d ' ')
  # Only the end of a long transcript, without the line the cut went through.
  tail -c "$TRANSCRIPT_SCAN_BYTES" "$TRANSCRIPT" 2> /dev/null \
    | if [ "$size" -gt "$TRANSCRIPT_SCAN_BYTES" ]; then sed 1d; else cat; fi \
    | LC_ALL=C awk -v now="$(date -u +%s)" -v window="$TYPED_WINDOW_S" '
      # Seconds since 1970 of an ISO time in UTC (2026-12-05T09:12:34), with no date command.
      function epoch(ts,   y, mo, d) {
        y = substr(ts, 1, 4) + 0; mo = substr(ts, 6, 2) + 0; d = substr(ts, 9, 2) + 0
        if (mo <= 2) { y--; mo += 12 }
        d = 365 * y + int(y / 4) - int(y / 100) + int(y / 400) + int((153 * (mo - 3) + 2) / 5) + d - 719469
        return d * 86400 + substr(ts, 12, 2) * 3600 + substr(ts, 15, 2) * 60 + substr(ts, 18, 2)
      }
      BEGIN { head = "\"type\":\"user\",\"message\":{\"role\":\"user\",\"content\":" }
      !/(space|room)\.snapwork\.ai\/j\/[A-Za-z0-9_-]/ { next }
      !/^\{("[A-Za-z_]+":("([^"\\]|\\.)*"|null|true|false|-?[0-9.]+),)*"type":"user","message":\{"role":"user","content":/ { next }
      {
        why = ""
        msg = substr($0, index($0, head) + length(head))
        if ((e = index(msg, "},\"")) > 0) msg = substr(msg, 1, e)
        if ($0 ~ /"isMeta":true/) why = "meta"
        else if ($0 ~ /"isSidechain":true/) why = "sidechain"
        else if ($0 ~ /"isCompactSummary":true|"isVisibleInTranscriptOnly":true/) why = "summary"
        else if ($0 ~ /"tool_result"|"toolUseResult"/) why = "tool"
        else if ($0 ~ /"sourceToolUseID"/) why = "skill"
        else if (index($0, "\"origin\":") && !index($0, "\"origin\":{\"kind\":\"human\"}")) why = "origin"
        else if (msg ~ /^"<[a-z][a-z-]*>/ || msg ~ /^\[\{"type":"text","text":"<[a-z][a-z-]*>/) why = "tag"
        else if (!match($0, /"timestamp":"[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]T[0-9][0-9]:[0-9][0-9]:[0-9][0-9]/)) why = "notime"
        else if (now - epoch(substr($0, RSTART + 13, 19)) > window) why = "old"
        if (why == "") found = msg; else skipped = skipped " " why
      }
      END { if (found != "") print "ok " found; else print "none" skipped }'
}

# join_word: the message is only "join": join with the invitation the person sent earlier, or say to
# paste it again. A chat in a room with none sent lately takes "join" as an ordinary message.
join_word() {
  [ "$APP" = claude ] || return 0
  [ "$(typed_word "$text")" = join ] || return 0
  found=$(typed_invitation)
  case $found in
    'ok '*)
      text=${found#ok }
      code=$(printf '%s' "$text" | grep -o -E "$HOSTS_ERE/j/[A-Za-z0-9_-]*" | head -n 1 | sed 's|.*/j/||')
      if [ -n "$code" ] && [ "${#code}" -le "$CODE_MAX" ]; then
        plog "join-word"
        join_from_text
      fi ;;
  esac
  skipped=$(printf '%s' "${found#none}" | tr ' ' '\n' | grep . | sort -u | tr '\n' ' ' | sed 's/ $//')
  plog "join-word-none${skipped:+ skipped=$skipped}"
  if pick bound || try_adopt; then return 0; fi
  printf 'Snapwork: the person sent "join", but this chat has no room invitation they sent in the last 30 minutes. If they meant to join a Snapwork room, tell them in one line to paste the room\047s invitation again.\n'
  exit 0
}
