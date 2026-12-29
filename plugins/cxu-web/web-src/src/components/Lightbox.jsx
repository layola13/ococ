import React, { useEffect, useState } from "react";

// Image gallery lightbox (prev/next, keyboard), same
// behavior as the previous front-end.
export default function Lightbox({ t, images, start, onClose }) {
  const [idx, setIdx] = useState(start || 0);
  useEffect(() => {
    const keys = (e) => {
      if (e.key === "Escape") onClose();
      if (e.key === "ArrowRight") setIdx((i) => (i + 1) % images.length);
      if (e.key === "ArrowLeft") setIdx((i) => (i - 1 + images.length) % images.length);
    };
    document.addEventListener("keydown", keys);
    return () => document.removeEventListener("keydown", keys);
  }, [images.length, onClose]);
  if (!images.length) return null;
  const cur = images[Math.min(idx, images.length - 1)];
  return (
    <div className="lightbox" role="dialog" aria-modal="true" onClick={onClose}>
      <img src={cur.src} alt={cur.cap || ""} onClick={(e) => e.stopPropagation()} />
      <div className="bar" onClick={(e) => e.stopPropagation()}>
        <button onClick={() => setIdx((idx - 1 + images.length) % images.length)}>← {t("prev")}</button>
        <span className="cap">{cur.cap || ""} · {idx + 1}/{images.length}</span>
        <button onClick={() => setIdx((idx + 1) % images.length)}>{t("next")} →</button>
        <button onClick={onClose}>✕ {t("close")}</button>
      </div>
    </div>
  );
}
