import { hasWorkspaceDragData, readWorkspaceDragData, type WorkspaceDragPayload } from "../../components/workspaceDrag";
import { hasDroppedFiles, readDroppedFiles } from "../../fileDrop";

export type TerminalDroppedAttachments = { files: File[]; workspace: WorkspaceDragPayload | null };

export function bindTerminalFileDrop(host: HTMLElement, options: {
  writable: () => boolean;
  highlight: (active: boolean) => void;
  drop: (attachments: TerminalDroppedAttachments) => void;
  error: (message: string) => void;
}): () => void {
  const accepts = (data: DataTransfer | null): data is DataTransfer => hasDroppedFiles(data) || hasWorkspaceDragData(data);
  const onHover = (event: DragEvent) => {
    if (!accepts(event.dataTransfer)) return;
    event.preventDefault();
    event.stopPropagation();
    const writable = options.writable();
    event.dataTransfer.dropEffect = writable ? "copy" : "none";
    options.highlight(writable);
  };
  const onLeave = (event: DragEvent) => {
    const view = host.ownerDocument.defaultView;
    if (!view || !(event.relatedTarget instanceof view.Node) || !host.contains(event.relatedTarget)) options.highlight(false);
  };
  const onDrop = (event: DragEvent) => {
    options.highlight(false);
    const data = event.dataTransfer;
    if (!accepts(data)) return;
    event.preventDefault();
    event.stopPropagation();
    if (!options.writable()) return;
    try {
      const workspace = readWorkspaceDragData(data);
      const files = workspace ? [] : readDroppedFiles(data);
      if (!workspace && files.length === 0) throw new Error("没有可添加的文件。");
      options.drop({ files, workspace });
    } catch (error) {
      options.error(error instanceof Error ? error.message : String(error));
    }
  };
  host.addEventListener("dragenter", onHover, true);
  host.addEventListener("dragover", onHover, true);
  host.addEventListener("dragleave", onLeave, true);
  host.addEventListener("drop", onDrop, true);
  return () => {
    host.removeEventListener("dragenter", onHover, true);
    host.removeEventListener("dragover", onHover, true);
    host.removeEventListener("dragleave", onLeave, true);
    host.removeEventListener("drop", onDrop, true);
    options.highlight(false);
  };
}