/** Reveal only within the strip; scrollIntoView would also move the workbench. */
export function revealTaskTab(strip: HTMLElement, threadId: string): void {
  const tab = Array.from(strip.querySelectorAll<HTMLElement>("[data-thread-id]")).find((entry) => entry.dataset.threadId === threadId);
  if (!tab || strip.clientWidth === 0) return;
  const viewport = strip.getBoundingClientRect();
  const bounds = tab.getBoundingClientRect();
  const right = viewport.left + strip.clientWidth;
  if (bounds.left < viewport.left) strip.scrollLeft += bounds.left - viewport.left;
  else if (bounds.right > right) strip.scrollLeft += bounds.right - right;
}