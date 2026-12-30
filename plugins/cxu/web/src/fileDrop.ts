/** Browsers protect drag data until drop: items/files can be empty on dragover. */
export function hasDroppedFiles(data: DataTransfer | null): boolean {
  return Boolean(data && (Array.from(data.types).includes("Files") || data.files.length || Array.from(data.items).some((item) => item.kind === "file")));
}

export function readDroppedFiles(data: DataTransfer): File[] {
  const items = Array.from(data.items).filter((item) => item.kind === "file");
  if (items.some((item) => item.webkitGetAsEntry?.()?.isDirectory)) {
    throw new Error("不能直接拖入文件夹，请选择其中的文件。");
  }
  return data.files.length ? Array.from(data.files) : items.map((item) => item.getAsFile()).filter((file): file is File => file !== null);
}