# Re:el(view)

A personal library of reviewed Instagram reels. Share a reel in WhatsApp, and a review card appears on the page.

## What is here

- `page/index.html`: the Re:el(view) page (a Claude artifact), with its cover image `thumb.png`.
- `scripts/reel.py`: turns a reel link into a caption, transcript, still frames and a cover thumbnail.
- `scripts/reel-watch.ps1`: watches the WhatsApp bot log for new links, runs the review and posts the reply.

## Good to know

- This is a cleaned copy of a personal project, shared for reference. Names and IDs are placeholders (`Owner`, `Partner`, `Friend`, `YOUR-...`): replace them with your own.
- The page reads its reviews from a Claude artifact database, so it shows no reels when opened outside Claude.
- The reviews, the WhatsApp bot and the `/reel` skill file that the watcher uses are not included.
- The scripts need Windows, Python (`openai-whisper`, `instaloader`, `requests`), yt-dlp, FFmpeg and Claude Code.
