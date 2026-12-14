
{{flutter_js}}
{{flutter_build_config}}

const query = new URLSearchParams(window.location.search);
const useSoftwareRendering = query.get("software-rendering") === "1";
const serviceWorkerVersion = {{flutter_service_worker_version}};

_flutter.loader.load({
  ...(serviceWorkerVersion ? { serviceWorkerSettings: { serviceWorkerVersion } } : {}),
  config: useSoftwareRendering
    ? { renderer: "canvaskit", canvasKitForceCpuOnly: true }
    : {},
});
