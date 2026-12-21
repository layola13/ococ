(* oracle_src tool_media.ml  *)
module Image = struct
  let name = "generate_image"
  let id = "opencode.tool.image-generate"
  let description =
    String.concat "\n"
      [
        "Generates a new image, or edits existing ones.";
        "Only call this when the user asks you to create or edit an \
         image. If you think an image would help but the user didn't ask \
         for one, ask them first instead of generating it.";
        "Images you pass are used as the source to edit, or as \
         references for style and subject.";
        "Each call makes one image. For several images, call it once per \
         image.";
        "It runs in the background: the call starts a job and returns \
         right away, and you are notified automatically when the image \
         is saved, with its path. Never poll, sleep, or check for the \
         file while you wait.";
        "Don't repeat a request unless the user asks.";
      ]
  let field_descriptions =
    [
      ( "prompt",
        "What to create, or for edits, what to change. Be specific about \
         subject, style, composition and any text that should appear in \
         the image." );
      ( "images",
        "Images to edit, or to use as references for style and subject \
         when creating a new image, in order (up to 16). Local file \
         paths (relative to the session directory or absolute) or \
         http(s) URLs." );
      ("aspect", "Aspect ratio as \"width:height\", such as \"16:9\" or \"1:1\".");
      ("resolution", "Output size tier, such as \"1K\", \"2K\", or \"4K\".");
      ( "model",
        "NEVER set this unless the user explicitly asks for a particular \
         image model or variant. The value is written as \
         \"providerID/modelID\", or \"providerID/modelID#variant\" to \
         include a variant. Do not guess the ID: look it up with the \
         models tool using type: \"image\", filtering to your own \
         provider first." );
      ( "path",
        "Where to save the image, relative to the session directory or \
         absolute. The extension is replaced with the image's real \
         format, and existing files are overwritten. Further images \
         from the same request go next to it with -1, -2, … before the \
         extension. Defaults to a new file in the session's temp folder." );
    ]
end

module Video = struct
  let name = "generate_video"
  let id = "opencode.tool.video-generate"
  let description =
    String.concat "\n"
      [
        "Generates a video from a prompt, optionally starting or ending \
         on given images and guided by reference images, videos or audio.";
        "Only call this when the user asks for a video: videos are slow \
         and expensive.";
        "It runs in the background, and you are notified with every \
         saved file when it finishes. Never poll, sleep, or check for \
         the file while you wait.";
      ]
  let field_descriptions =
    [
      ( "prompt",
        "What happens in the video. Describe the subject, action, camera \
         movement, style and, when sound is on, any dialogue or sound." );
      ( "start",
        "Image the video starts on exactly. A local file path (relative \
         to the session directory or absolute) or an http(s) URL." );
      ("end", "Image the video ends on exactly. A local file path or an http(s) URL.");
      ( "references",
        "Images, videos or audio that guide the subject, style, motion \
         or voice without being shown as-is. Local file paths or \
         http(s) URLs." );
      ("duration", "Length in seconds.");
      ( "aspect",
        "Aspect ratio as \"width:height\", such as \"16:9\" or \"9:16\", \
         or \"auto\" to follow the start image." );
      ("resolution", "Output resolution, such as \"480p\", \"720p\", \"1080p\" or \"4k\".");
      ("sound", "Whether the video has generated sound. Unset uses the model's default.");
      ( "model",
        "NEVER set this unless the user explicitly asks for a particular \
         video model or variant. The value is written as \
         \"providerID/modelID\", or \"providerID/modelID#variant\" to \
         include a variant. Do not guess the ID: look it up with the \
         models tool using type: \"video\", filtering to your own \
         provider first." );
      ( "path",
        "Where to save the video, relative to the session directory or \
         absolute, usually ending in .mp4. An existing file is \
         overwritten. Further videos from the same job go next to it \
         with -1, -2, … before the extension. Defaults to a new file \
         in the session's temp folder." );
    ]
end
