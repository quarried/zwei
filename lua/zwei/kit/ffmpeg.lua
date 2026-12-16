local u = require("zwei.kit").util

local FILE <const> = { "file", "file", "Media File" }

local function ff(args)
  local argv = { "ffmpeg", "-hide_banner", "-loglevel", "error", "-n" }
  for _, a in ipairs(args) do
    argv[#argv + 1] = a
  end
  u.exec(argv, { timeout = 3600 })
  local file = zwei.fs.stat(argv[#argv])
  if not file or file.size == 0 then error("No media was written. Check the input and time range", 0) end
end

return {
  name = "ffmpeg",
  title = "FFmpeg",
  cli = "ffmpeg",
  icon = "symbol:film",
  url = "https://ffmpeg.org",
  summary = "Inspect, convert, trim and compress media",
  actions = {
    {
      "info",
      "Media Info",
      needs = "cli:ffprobe",
      params = { FILE },
      returns = "{duration, size, format, streams}",
      run = function(p)
        local d = u.json { "ffprobe", "-v", "error", "-print_format", "json", "-show_format", "-show_streams", p.file }
        local streams = {}
        for _, s in ipairs(d.streams or {}) do
          streams[#streams + 1] = {
            type = s.codec_type,
            codec = s.codec_name,
            width = s.width,
            height = s.height,
            rate = s.avg_frame_rate,
            channels = s.channels,
          }
        end
        local f = d.format or {}
        return {
          duration = tonumber(f.duration),
          size = tonumber(f.size),
          format = f.format_long_name,
          bitrate = tonumber(f.bit_rate),
          streams = streams,
        }
      end,
    },
    {
      "convert",
      "Convert",
      params = { FILE, { "to", "string", "Format", hint = "mp4, mov, mp3, wav, webm, …" } },
      returns = "output path",
      run = function(p)
        local ext = p.to:gsub("^%.", ""):lower()
        if not ext:match("^[a-z0-9]+$") then error("Enter a file extension such as mp4", 0) end
        local out = u.sibling(p.file, ext)
        ff { "-i", p.file, out }
        return out
      end,
    },
    {
      "audio",
      "Extract Audio",
      params = { FILE, { "format", "enum", choices = { "m4a", "mp3", "wav" }, default = "m4a" } },
      returns = "output path",
      run = function(p)
        local out = u.sibling(p.file, p.format)
        local codec = { m4a = { "-c:a", "aac", "-b:a", "192k" }, mp3 = { "-c:a", "libmp3lame", "-q:a", "2" }, wav = {} }
        local args = { "-i", p.file, "-vn" }
        for _, a in ipairs(codec[p.format]) do
          args[#args + 1] = a
        end
        args[#args + 1] = out
        ff(args)
        return out
      end,
    },
    {
      "gif",
      "Make GIF",
      params = { FILE, { "fps", "number", default = 12 }, { "width", "number", default = 480 } },
      returns = "output path",
      run = function(p)
        if p.width < 1 or p.fps <= 0 then error("Choose a positive width and frame rate", 0) end
        local out = u.sibling(p.file, "gif")
        local vf = string.format(
          "fps=%g,scale=%d:-1:flags=lanczos,split[a][b];[a]palettegen[p];[b][p]paletteuse",
          p.fps,
          math.floor(p.width)
        )
        ff { "-i", p.file, "-vf", vf, out }
        return out
      end,
    },
    {
      "compress",
      "Compress Video",
      params = { FILE, { "quality", "number", default = 28, hint = "CRF 18 (best) – 35 (smallest)" } },
      returns = "output path",
      run = function(p)
        if p.quality < 0 or p.quality > 51 then error("Use a quality setting between 0 and 51", 0) end
        local out = u.sibling(p.file, "mp4", " small")
        ff {
          "-i",
          p.file,
          "-c:v",
          "libx264",
          "-crf",
          tostring(math.floor(p.quality)),
          "-preset",
          "medium",
          "-c:a",
          "aac",
          "-b:a",
          "128k",
          out,
        }
        return out
      end,
    },
    {
      "trim",
      "Trim",
      params = { FILE, { "start", "duration", hint = "1m30s" }, { "length", "duration", hint = "45s" } },
      returns = "output path",
      run = function(p)
        if p.start < 0 or p.length <= 0 then error("Choose a nonnegative start time and positive length", 0) end
        local ext = u.need(zwei.path.ext(p.file), "Choose a media file with an extension")
        local out = u.sibling(p.file, ext, " trimmed")
        ff { "-ss", tostring(p.start), "-i", p.file, "-t", tostring(p.length), "-c", "copy", out }
        return out
      end,
    },
    {
      "thumbnail",
      "Thumbnail",
      params = { FILE, { "at", "duration", default = 1 } },
      returns = "PNG path",
      run = function(p)
        if p.at < 0 then error("Choose a time at or after zero", 0) end
        local out = u.sibling(p.file, "png")
        ff { "-ss", tostring(p.at), "-i", p.file, "-frames:v", "1", out }
        return out
      end,
    },
  },
}
