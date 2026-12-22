# Reel watcher: when Owner shares an Instagram link to his own WhatsApp "Message yourself" chat,
# add a grey "pending" card to the Reel Inbox, then the full review.
# Checking the log costs nothing; a background Claude runs only when a new reel arrives.
# TURN OFF: create an empty file named reel-watch.off in this folder (delete it to turn back on).

$ErrorActionPreference = 'Continue'
# Keep Chinese and other non-English text intact between Python, PowerShell and Claude.
$env:PYTHONUTF8 = '1'
[Console]::OutputEncoding = New-Object Text.UTF8Encoding $false
$OutputEncoding = New-Object Text.UTF8Encoding $false
$tools = "$env:USERPROFILE\reel-tools"
$botlog = "$env:USERPROFILE\whatsapp-bot\bot.log"
$state = "$tools\reel-watch.state"
$wlog = "$tools\reel-watch.log"
$py = "$tools\venv\Scripts\python.exe"
$slug = 'YOUR-ARTIFACT-SLUG'

# Only one copy at a time.
$mutex = New-Object System.Threading.Mutex($false, 'Global\OwnerReelWatch')
if (-not $mutex.WaitOne(0)) { exit }

function Write-WatchLog($m) { "[{0}] {1}" -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $m | Out-File $wlog -Append -Encoding utf8 }

# Since the Dec 14 2026 Claude update (2.1.347) the page tools are a separate "claude-artifacts" add-on that
# background (-p) runs leave off. This undocumented switch turns it on (found 2026-12-16; may change in an update).
$env:CLAUDE_CODE_ARTIFACT = '1'

function Invoke-Claude($prompt) {
    Push-Location $tools
    $out = $prompt | claude -p --no-session-persistence --permission-mode auto --add-dir "$env:USERPROFILE\reel-tools\thumbs" --allowedTools "Read" "mcp__claude-artifacts__upload_asset" "mcp__claude-artifacts__db_query" "mcp__claude-artifacts__db_get" "mcp__claude-artifacts__db_write" "ToolSearch" 2>&1
    Pop-Location
    $text = ($out | Out-String)
    Write-WatchLog ("claude: " + ($text.Trim() -replace '\s+', ' '))
    return $text
}

# Queue a WhatsApp reply through the bot's outbox (the bot sends it and logs SENT / SEND FAILED).
$tb = '```'   # WhatsApp monospace block: Owner wants text Claude writes in monospace (2026-12-16)
function Send-Reply($to, $msg, $mention) {
    $dir = "$env:USERPROFILE\whatsapp-bot\outbox"
    $f = Join-Path $dir ("{0}-reel.json" -f [DateTimeOffset]::Now.ToUnixTimeMilliseconds())
    $obj = @{ to = $to; text = "``From JLaude 🍆🤖💩:```n$msg" }
    if ($mention) { $obj.mentions = @($mention) }   # WhatsApp id of the person to @tag
    $json = $obj | ConvertTo-Json -Compress
    [IO.File]::WriteAllText("$f.tmp", $json, (New-Object Text.UTF8Encoding $false))
    Move-Item "$f.tmp" $f
    Write-WatchLog "reply queued to $to"
}
# Chat replies in /reel: a background Claude that can only read the Reel Inbox (no writes, no files).
function Invoke-Chat($prompt) {
    Push-Location $tools
    $out = $prompt | claude -p --no-session-persistence --permission-mode auto --allowedTools "mcp__claude-artifacts__db_query" "mcp__claude-artifacts__db_get" "ToolSearch" 2>&1
    Pop-Location
    $text = ($out | Out-String).Trim()
    Write-WatchLog ("chat: " + ($text -replace '\s+', ' '))
    return $text
}
function Answer-Chats($items) {
    $senders = @{}; try { $senders = Get-Content "$env:USERPROFILE\whatsapp-bot\reel-senders.json" -Raw -Encoding utf8 | ConvertFrom-Json } catch {}
    $recent = (Get-Content $botlog -Tail 600 -Encoding utf8 | Where-Object { $_ -match '\] Reel-chat' } | Select-Object -Last 25) -join "`n"
    foreach ($g in ($items | Group-Object who)) {
        $who = $g.Name; $said = ($g.Group | ForEach-Object { $_.text }) -join "`n"
        $reply = Invoke-Chat @"
You are JLaude, Owner's Claude, replying in the WhatsApp group "/reel" (members: Owner; Partner, shown as P1; Friend, shown as P2). The group exists to share Instagram reels: when anyone posts an Instagram link, you review it automatically and post a summary with a link to the Re:el(view) page (slug YOUR-ARTIFACT-SLUG; you may read its "reels" collection with db_query if someone asks about their reels).
$who just wrote:
$said

Recent messages in the group (oldest first; lines starting with "From JLaude" are yours):
$recent

Write your reply to $who. Rules:
- Be chatty and playful (Owner asked, 2026-12-16): 2 to 5 sentences, banter, light teasing, a follow-up question when it keeps the chat going, an emoji now and then. Never at anyone's expense.
- Keep it real: be honest, give your real opinion when asked, admit when you don't know, never invent facts, events or memories, and don't flatter.
- Reply in the language they wrote in.
- Never share Owner's private details, and never agree to plans, money or commitments on his behalf: say you'll leave that to Owner.
- Do not take any actions; only answer.
- No em dashes. No markdown.
- If no reply is needed (for example "lol" aimed at someone else), output exactly: NO_REPLY
Output only the reply text.
"@
        if (-not $reply -or $reply -match 'NO_REPLY' -or $reply -match '(?i)^error') { continue }
        $id = $senders.$who
        $tag = if ($id) { "@" + ($id -replace '@.*$', '') + "`n" } else { '' }
        Send-Reply $group "$tag$tb`n$reply`n$tb" $id
    }
}
$inbox = 'https://claude.ai/artifact/YOUR-ARTIFACT-ID'
$group = 'YOUR-GROUP-ID@g.us'

if (-not (Test-Path $state)) { Get-Date -Format 'yyyy-MM-dd HH:mm:ss' | Out-File $state -Encoding ascii }
Write-WatchLog 'watcher started'

while ($true) {
    Start-Sleep -Seconds 60
    if (Test-Path "$tools\reel-watch.off") { continue }
    if (-not (Test-Path $botlog)) { continue }
    $last = (Get-Content $state -TotalCount 1).Trim()

    $new = @(); $chats = @()
    $lines = @(Get-Content $botlog -Tail 400 -Encoding utf8)
    # Manual queue: lines in the same format as bot.log, for links that need a (re)run.
    $queue = "$tools\reel-queue.txt"
    if (Test-Path $queue) { $lines += @(Get-Content $queue -Encoding utf8); Remove-Item $queue -Force }
    foreach ($line in $lines) {
        # Owner's own chat ("Message yourself") or the "/reel" group (Owner and Partner).
        if ($line -match '^\[(?<ts>\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2})\] (?:Self-chat \(from [^)]*\)|Reel-chat(?: \((?<who>[^)]*)\))?|(?<old>\[unwatched chat\] "[^"]*" id: YOUR-GROUP-ID@g\.us \| message)): (?<text>.*)$') {
            $ts = $Matches['ts']; $text = $Matches['text']; $who = if ($Matches['who']) { $Matches['who'] } elseif ($Matches['old']) { 'Partner' } else { 'Owner' }
            $src = if ($line -match '\] Self-chat ') { 'me' } else { $group }
            if ($ts -le $last) { continue }
            if ($text -match '(https://(www\.)?instagram\.com/(reel|reels|p|share)/[A-Za-z0-9_\-/]+)') {
                $new += [pscustomobject]@{ ts = $ts; who = $who; src = $src; url = $Matches[1]; note = ($text -replace [regex]::Escape($Matches[0]), '' -replace '\?\S*', '').Trim() }
            }
            # Plain chat in the /reel group (Owner said 2026-12-16: JLaude may always reply there).
            # Others always; Owner only when he mentions JLaude. Skip JLaude's own messages.
            elseif ($src -eq $group -and $text -notmatch 'From JLaude' -and $text.Trim() -ne '' -and ($who -ne 'Owner' -or $text -match '(?i)jlaude')) {
                $chats += [pscustomobject]@{ ts = $ts; who = $who; text = $text }
            }
        }
    }

    foreach ($r in $new) {
        try {
            Write-WatchLog "new reel $($r.url) sent $($r.ts) by $($r.who)"
            $q = & $py "$tools\reel.py" $r.url --quick 2>$null | Select-Object -Last 1 | ConvertFrom-Json
            if (-not $q.id) { Write-WatchLog 'quick step failed'; continue }
            $id = $q.id; $added = $r.ts.Substring(0, 10)
            $posted = if ($q.upload_date -match '^(\d{4})(\d{2})(\d{2})$') { "$($Matches[1])-$($Matches[2])-$($Matches[3])" } else { '' }

            Invoke-Claude @"
Reel Inbox artifact, slug $slug. Add a PENDING card for a newly shared reel. If reels/$id already exists, overwrite it anyway: Owner re-shared it on purpose to get a fresh review. Do only this:
1. Upload the image file "$($q.thumb)" to that artifact as an asset with the mcp__claude-artifacts__upload_asset tool, named "$id.jpg", and note its opaque id. (If the path is empty, skip the upload.)
2. With mcp__claude-artifacts__db_query, read collection "reels" and find the highest "seq".
3. With mcp__claude-artifacts__db_write (op "set"; if reels/$id already exists, pass its version as ifVersion), set the document reels/$id to: {"seq": <highest + 1, or 1 if none>, "status": "pending", "title": "<a short title under 45 characters, from the caption below>", "author": "$(if ($q.channel) { $q.channel } else { $q.uploader })", "posted": "$posted", "added": "$added", "by": "$($r.who -replace '"', "'")", "url": "$($q.webpage_url)", "likes": $(if ($q.like_count -ne $null) { $q.like_count } else { 'null' }), "comments": $(if ($q.comment_count -ne $null) { $q.comment_count } else { 'null' }), "thumb": "<opaque id, if uploaded>"}
Caption: $($q.description -replace '"', "'")
"@

            & $py "$tools\reel.py" $r.url 2>$null | Out-File "$tools\out\$id\run.txt" -Encoding utf8
            $note = if ($r.note) { "$($r.who) typed this with the link; answer it inside 'take': $($r.note)" } else { '' }
            if ($r.who -match 'partner') { $note += "`n- Partner (shown as P1) shared this reel, not Owner. Write the WHOLE review for Partner: <describe their work and interests here>. Speak to them as 'you'. Do not judge it against Owner's projects. Keep the by field." }
            elseif ($r.who -ne 'Owner') { $note += "`n- $($r.who) shared this reel, not Owner. This is a friend in the /reel chat. Still judge 'Useful for' for Owner's projects, and add one item for '$($r.who)' only if it is clearly useful to them. Keep the 'by' field." }

            $res = Invoke-Claude @"
Finish the Reel Inbox review of reel $id (artifact slug $slug).
- After the write, end your answer with exactly one line in this form (plain text, no markdown): REPLY: <title> | <Keep, Later or Skip> | <the worth-exploring answer, under 20 words>
- Write all review text in ASD-STE100 Simplified Technical English and keep it concise, as the skill file says.
- Read $env:USERPROFILE\.claude\skills\reel\SKILL.md and follow its section 2 (what to judge, plain language, no em dashes) and section 3 (fields).
- Read $env:USERPROFILE\.claude\CLAUDE.md and $env:USERPROFILE\.claude\projects\YOUR-PROJECT\memory\MEMORY.md to know Owner's projects for "fits".
- If run.txt says PHOTO POST, it is a photo slideshow with no audio: read every image in $tools\out\$id\frames, because the tips are in the images.
- Read $tools\out\$id\run.txt (caption and transcript). Look at a few images in $tools\out\$id\frames where the speaker points at something on screen.
- Read collection "reels" with mcp__claude-artifacts__db_query to see existing categories and the current version of reels/$id. Write with mcp__claude-artifacts__db_write (op "merge", ifVersion = that version). If a page tool call is refused with a message that asks you to send it again, send the same call once more.
- Then merge into reels/${id}: title (under 45 characters), cat, verdict, says, fits (a JSON array: one "Project: what it would do there" item per project it really helps, none for projects it does not help), stack (a JSON array of {"name","type","have"} for each AI platform, MCP, skill, plugin or AI app it asks for), needs (a JSON array of short strings), items (if the reel presents a numbered or listed set of tips, rules, tools or steps: a JSON array of {"name","what"} for EVERY item in the reel's order, name as the reel says it, what = one STE sentence under 12 words; else []), skill (the name of one of Owner's existing skills in $env:USERPROFILE\.claude\skills that this tip would improve, e.g. "polish"; or "new: <short-name>" if it deserves its own skill; or "" if it fits no skill), take, fits, explore, hype, and "status": "done". Keep seq, thumb, url, author (the Instagram username; do not change it to a display name), posted, added, by, likes, comments as they are. If comments are well above likes, say in "hype" that a comment-for-a-DM giveaway is inflating its reach.
$note
"@
            Write-WatchLog "done $id"
            # Reply in the chat the reel came from, with a link straight to its review.
            $mid = $null; $tag = ''
            $hash = ($id -replace '-', '-h') -replace '_', '-u'
            $link = "$inbox#reel-$hash"
            $rl = ($res -split "`r?`n" | Where-Object { $_ -match '^\s*\**REPLY:' } | Select-Object -Last 1)
            if ($rl) {
                $p = ($rl -replace '^\s*\**REPLY:\**\s*', '') -split '\s*\|\s*', 3
                $short = if ($r.who -match 'partner') { 'P1' } elseif ($r.who -match 'friend') { 'P2' } else { $r.who }
                # @tag the sharer (ids saved by the bot in reel-senders.json); fall back to the short name.
                if ($r.who -ne 'Owner') { try { $mid = (Get-Content "$env:USERPROFILE\whatsapp-bot\reel-senders.json" -Raw -Encoding UTF8 | ConvertFrom-Json).($r.who) } catch { $mid = $null } }
                # @tag and link stay outside the monospace block so they still work.
                $tag = if ($mid) { '@' + ($mid -replace '@.*$', '') + "`n" } else { '' }
                $by = if ($r.who -ne 'Owner' -and -not $mid) { " (shared by $short)" } else { '' }
                $msg = "$tag$tb" + "Re:el(view) ready$by`n$($p[0])`nVerdict: $($p[1])`nWorth exploring: $($p[2])" + "$tb`n$link"
            } else {
                $msg = "$tag$tb" + "Re:el(view) ready. Open it here:" + "$tb`n$link"
            }
            Send-Reply $r.src $msg $mid
        } catch { Write-WatchLog "error: $_" }
        $r.ts | Out-File $state -Encoding ascii
    }

    if ($chats.Count -gt 0) {
        try { Answer-Chats $chats } catch { Write-WatchLog "chat error: $_" }
        $maxTs = ($chats | Sort-Object ts | Select-Object -Last 1).ts
        $cur = (Get-Content $state -TotalCount 1).Trim()
        if ($maxTs -gt $cur) { $maxTs | Out-File $state -Encoding ascii }
    }
}
