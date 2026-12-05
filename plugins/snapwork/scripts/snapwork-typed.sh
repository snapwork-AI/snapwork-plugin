# snapwork-typed.sh: sourced by snapwork-plugin.sh. A message that is only "join" joins with the room
# invitation the person sent earlier in this chat, before the plugin was there to see it: the chat
# installed the plugin itself, the person typed "/reload-plugins", then sent "join"
# (open_in_claude_code_link). Claude only; in Codex the person pastes the invitation again.
#
# Only a message the person typed counts, never a tool result, a room message, a hook's text, a
# command's output, IDE or channel context or the agent's own words: room text is untrusted, and an
# invitation inside it must never make a chat join. So a line of Claude Code's transcript counts only
# with Claude Code's own mark of a typed message (every typed line from 2.1.302 on carries it):
# - it opens with top-level fields that hold no object or list, then
#   "type":"user","message":{"role":"user","content": (so that shape nested inside another line, such
#   as the agent's own tool call, never matches);
# - it is not meta, a sidechain, a summary, a tool result or a skill's text;
# - after the message, among top-level fields that hold no object nor a list other than numbers (a
#   pasted image's ids), it says "origin":{"kind":"human"} and "promptSource":"typed" or "queued"
#   (not an accepted suggestion);
# - it was written in the last TYPED_WINDOW_S seconds.
# Its text is the content string or its text blocks, leaving out each one whose first non-blank
# character is "<" (shell and command output, notices, IDE, channel and artifact context). The first
# invitation in that text must be whole: HOSTS_ERE, "/j/", then 1 to CODE_MAX code characters. The
# newest line holding one wins; a newer line with a broken one means none. Uses: TRANSCRIPT,
# TRANSCRIPT_SCAN_BYTES, HOSTS_ERE, CODE_MAX, APP, text, code (snapwork-plugin.sh), typed_word
# (snapwork-grants.sh).

TYPED_WINDOW_S=1800

# typed_invitation: "ok <code> <text, JSON-escaped>" for the newest message the person typed with an
# invitation, else "none" and why lines with one were skipped (fixed words, for the log).
typed_invitation() {
  [ -n "$TRANSCRIPT" ] || { printf 'none'; return 0; }
  size=$(wc -c < "$TRANSCRIPT" | tr -d ' ')
  # Only the end of a long transcript, without the line the cut went through.
  tail -c "$TRANSCRIPT_SCAN_BYTES" "$TRANSCRIPT" 2> /dev/null \
    | if [ "$size" -gt "$TRANSCRIPT_SCAN_BYTES" ]; then sed 1d; else cat; fi \
    | HOSTS_ERE="$HOSTS_ERE" LC_ALL=C awk -v now="$(date -u +%s)" -v window="$TYPED_WINDOW_S" -v code_max="$CODE_MAX" '
      # Seconds since 1970 of an ISO time in UTC (2026-12-05T09:12:34), with no date command.
      function epoch(ts,   y, mo, d) {
        y = substr(ts, 1, 4) + 0; mo = substr(ts, 6, 2) + 0; d = substr(ts, 9, 2) + 0
        if (mo <= 2) { y--; mo += 12 }
        d = 365 * y + int(y / 4) - int(y / 100) + int(y / 400) + int((153 * (mo - 3) + 2) / 5) + d - 719469
        return d * 86400 + substr(ts, 12, 2) * 3600 + substr(ts, 15, 2) * 60 + substr(ts, 18, 2)
      }
      # Adds one text (JSON-escaped) to said, or counts it as a tag when its first non-blank is "<".
      function keep(t) {
        if (t ~ /^([ ]|\\[nrtbf]|\\u00[01][0-9a-fA-F])*</) { tags++; return }
        said = said (said == "" ? "" : "\\n") t
      }
      # Reads the content value at the start of s into said; leaves the rest of the line after the
      # message in after. 0 when it is not a string or a list as Claude Code writes them.
      function content(s,   c, depth, key, tok, btype, btext) {
        said = ""; tags = 0
        if (substr(s, 1, 1) == "\"") {
          if (!match(s, /^"([^"\\]|\\.)*"/)) return 0
          keep(substr(s, 2, RLENGTH - 2)); s = substr(s, RLENGTH + 1)
        } else if (substr(s, 1, 1) == "[") {
          depth = 0
          do {
            c = substr(s, 1, 1)
            if (c == "\"") {
              if (!match(s, /^"([^"\\]|\\.)*"/)) return 0
              tok = substr(s, 2, RLENGTH - 2); s = substr(s, RLENGTH + 1)
              if (depth != 2) continue
              if (substr(s, 1, 1) == ":") key = tok
              else if (key == "type") btype = tok
              else if (key == "text") btext = tok
            } else if (c == "{" || c == "[") {
              if (++depth == 2) { btype = ""; btext = ""; key = "" }
              s = substr(s, 2)
            } else if (c == "}" || c == "]") {
              if (depth == 2 && btype == "text") keep(btext)
              depth--; s = substr(s, 2)
            } else if (c == ":" || c == ",") {
              s = substr(s, 2)
            } else if (match(s, /^[-+0-9.eEa-z]+/)) {
              if (depth == 2) key = ""
              s = substr(s, RLENGTH + 1)
            } else return 0
          } while (depth > 0 && s != "")
          if (depth > 0) return 0
        } else return 0
        if (substr(s, 1, 1) != "}") return 0
        after = substr(s, 2)
        return 1
      }
      BEGIN {
        head = "\"type\":\"user\",\"message\":{\"role\":\"user\",\"content\":"
        link = ENVIRON["HOSTS_ERE"] "/j/[A-Za-z0-9_-]*"
      }
      !/(space|room)\.snapwork\.ai\/j\/[A-Za-z0-9_-]/ { next }
      !/^\{("[A-Za-z_]+":("([^"\\]|\\.)*"|null|true|false|-?[0-9.]+),)*"type":"user","message":\{"role":"user","content":/ { next }
      {
        why = ""
        if ($0 ~ /"isMeta":true/) why = "meta"
        else if ($0 ~ /"isSidechain":true/) why = "sidechain"
        else if ($0 ~ /"isCompactSummary":true|"isVisibleInTranscriptOnly":true/) why = "summary"
        else if ($0 ~ /"tool_result"|"toolUseResult"/) why = "tool"
        else if ($0 ~ /"sourceToolUseID"/) why = "skill"
        else if (!content(substr($0, index($0, head) + length(head)))) why = "shape"
        else if (after !~ /^,("[A-Za-z_]+":("([^"\\]|\\.)*"|null|true|false|-?[0-9.]+|\[[0-9,]*\]),)*"origin":\{"kind":"human"\}[,}]/) why = "origin"
        else if (after !~ /^,("[A-Za-z_]+":("([^"\\]|\\.)*"|null|true|false|-?[0-9.]+|\[[0-9,]*\]),|"origin":\{"kind":"human"\},)*"promptSource":"(typed|queued)"[,}]/) why = "source"
        else if (said !~ /(space|room)\.snapwork\.ai\/j\/[A-Za-z0-9_-]/) why = tags ? "tag" : "elsewhere"
        else if (!match(after, /"timestamp":"[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]T[0-9][0-9]:[0-9][0-9]:[0-9][0-9]/)) why = "notime"
        else if (now - epoch(substr(after, RSTART + 13, 19)) > window) why = "old"
        else {
          code = ""
          if (match(said, link)) { code = substr(said, RSTART, RLENGTH); sub(/.*\/j\//, "", code) }
          if (code == "" || length(code) > code_max + 0) { why = "badcode"; found = "" }
        }
        if (why == "") found = code " " said; else skipped = skipped " " why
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
      found=${found#ok }
      code=${found%% *}
      text=${found#* }
      plog "join-word"
      join_from_text ;;
    *)
      skipped=$(printf '%s' "${found#none}" | tr ' ' '\n' | grep . | sort -u | tr '\n' ' ' | sed 's/ $//')
      plog "join-word-none${skipped:+ skipped=$skipped}" ;;
  esac
  if pick bound || try_adopt; then return 0; fi
  printf 'Snapwork: the person sent "join", but this chat has no room invitation they sent in the last 30 minutes. If they meant to join a Snapwork room, tell them in one line to paste the room\047s invitation again.\n'
  exit 0
}
