const { contextBridge, ipcRenderer, webUtils } = require("electron");
contextBridge.exposeInMainWorld("assistant", {
  call: (action, data) => ipcRenderer.invoke("assistant", action, data),
  file: (file) => webUtils.getPathForFile(file),
  subscribe: (listener) => {
    const handler = (_, event) => listener(event);
    ipcRenderer.on("update", handler);
    return () => ipcRenderer.removeListener("update", handler);
  },
});
