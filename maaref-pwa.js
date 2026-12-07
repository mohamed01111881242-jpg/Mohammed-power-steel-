(() => {
  if (!("serviceWorker" in navigator)) return;
  const secure = window.isSecureContext || location.hostname === "localhost";
  if (!secure) return;
  window.addEventListener("load", () => {
    navigator.serviceWorker.register("./sw.js", { scope: "./" })
      .catch((error) => console.warn("تعذر تفعيل وضع معارف المحدود دون اتصال:", error));
  }, { once: true });
})();
