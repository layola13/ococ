(* Narrow face of lib/tool_media.ml: registry constants only,
   verbatim. *)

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
end
