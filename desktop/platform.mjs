import { execFile, spawn } from "node:child_process";
import { promisify } from "node:util";
import { existsSync } from "node:fs";
import { join } from "node:path";

const exec = promisify(execFile);
const ps = process.platform === "win32" ? "powershell.exe" : "pwsh";

export const platformName =
  process.platform === "darwin"
    ? "macOS"
    : process.platform === "win32"
      ? "Windows"
      : process.platform === "linux"
        ? "Linux"
        : process.platform;
export const isWindows = process.platform === "win32";
export const isMac = process.platform === "darwin";

export function nativeBinary(root) {
  const path = join(root, "dist", "assistant-native");
  return isMac && existsSync(path) ? path : null;
}

function powershell(command, env = {}, options = {}) {
  return exec(
    ps,
    ["-NoLogo", "-NoProfile", "-NonInteractive", "-Command", command],
    {
      ...options,
      env: { ...process.env, ...env },
      windowsHide: true,
    },
  );
}

export async function speak(text, { voice = "", rate = 190 } = {}) {
  if (!text) return;
  if (isMac) {
    const child = spawn("/usr/bin/say", [
      "-r",
      String(rate),
      ...(voice ? ["-v", voice] : []),
    ]);
    child.stdin.on("error", () => {});
    child.stdin.end(text);
    return;
  }
  if (isWindows) {
    const psRate = Math.max(
      -10,
      Math.min(10, Math.round((Number(rate) - 180) / 20)),
    );
    await powershell(
      "$s = New-Object System.Speech.Synthesis.SpeechSynthesizer; " +
        `$s.Rate = ${psRate}; ` +
        (voice ? `$s.SelectVoice($env:ASSISTANT_VOICE); ` : "") +
        "$s.Speak($env:ASSISTANT_TEXT); $s.Dispose()",
      { ASSISTANT_TEXT: text, ASSISTANT_VOICE: voice },
    );
    return;
  }
  for (const command of ["spd-say", "espeak-ng", "espeak"]) {
    try {
      const child = spawn(command, [text]);
      child.on("error", () => {});
      return;
    } catch {}
  }
}

export function startDictation(native) {
  if (isMac && native) return spawn(native, ["listen"]);
  if (isWindows) {
    const script =
      "Add-Type -AssemblyName System.Speech; " +
      "$r = New-Object System.Speech.Recognition.SpeechRecognitionEngine; " +
      "$r.LoadGrammar((New-Object System.Speech.Recognition.DictationGrammar)); " +
      "$r.SetInputToDefaultAudioDevice(); " +
      "$x = $r.Recognize(); if ($x) { [Console]::Out.Write($x.Text) }; $r.Dispose()";
    return spawn(
      ps,
      ["-NoLogo", "-NoProfile", "-NonInteractive", "-Command", script],
      {
        windowsHide: true,
      },
    );
  }
  throw Error(`${platformName} 暂不支持系统听写，请直接输入文字`);
}

export async function voices(native) {
  if (isMac && native) {
    const { stdout } = await exec(native, ["voices"]);
    return stdout.trim().split("\n").filter(Boolean);
  }
  if (isWindows) {
    const { stdout } = await powershell(
      "Add-Type -AssemblyName System.Speech; " +
        "(New-Object System.Speech.Synthesis.SpeechSynthesizer).GetInstalledVoices() | " +
        "ForEach-Object { $_.VoiceInfo.Name }",
    );
    return stdout.trim().split(/\r?\n/).filter(Boolean);
  }
  return [];
}

export async function screenshot(path) {
  if (isMac) {
    await exec("/usr/sbin/screencapture", ["-x", path]);
    return path;
  }
  if (isWindows) {
    const script =
      "Add-Type -AssemblyName System.Windows.Forms; " +
      "Add-Type -AssemblyName System.Drawing; " +
      "$b = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds; " +
      "$i = New-Object System.Drawing.Bitmap($b.Width,$b.Height); " +
      "$g = [System.Drawing.Graphics]::FromImage($i); " +
      "$g.CopyFromScreen($b.Location,[System.Drawing.Point]::Empty,$b.Size); " +
      "$i.Save($env:ASSISTANT_SCREEN,[System.Drawing.Imaging.ImageFormat]::Png); " +
      "$g.Dispose(); $i.Dispose()";
    await powershell(script, { ASSISTANT_SCREEN: path });
    return path;
  }
  for (const [command, args] of [
    ["gnome-screenshot", ["-f", path]],
    ["import", ["-window", "root", path]],
    ["scrot", [path]],
  ]) {
    try {
      await exec(command, args);
      return path;
    } catch {}
  }
  throw Error(`${platformName} 找不到可用的截图工具`);
}

export async function calendarEvents(native) {
  if (isMac && native) {
    const { stdout } = await exec(native, ["events"], {
      timeout: 60000,
      maxBuffer: 5 * 1024 * 1024,
    });
    return JSON.parse(stdout);
  }
  if (isWindows) {
    // Outlook is optional. The fallback returns an empty calendar instead of
    // preventing mail, finance and project features from starting.
    const script =
      "$o = New-Object -ComObject Outlook.Application; " +
      "$f = $o.GetNamespace('MAPI').GetDefaultFolder(9); " +
      "$items = $f.Items; $items.IncludeRecurrences = $true; $items.Sort('[Start]'); " +
      "$from = Get-Date; $to = $from.AddDays(7); $out = @(); " +
      "foreach ($x in $items) { if ($x.Start -ge $from -and $x.Start -lt $to) { " +
      "$out += [pscustomobject]@{title=$x.Subject; time=$x.Start.ToUniversalTime().ToString('o'); end=$x.End.ToUniversalTime().ToString('o'); place=$x.Location; allDay=[bool]$x.AllDayEvent} } }; " +
      "$out | ConvertTo-Json -Compress";
    try {
      const { stdout } = await powershell(script, {
        timeout: 60000,
        maxBuffer: 5 * 1024 * 1024,
      });
      return stdout.trim() ? JSON.parse(stdout) : [];
    } catch {
      return [];
    }
  }
  return [];
}

export async function transcribe(native, path) {
  if (isMac && native) {
    const { stdout } = await exec(native, ["transcribe", path], {
      timeout: 900000,
      maxBuffer: 5 * 1024 * 1024,
    });
    return stdout.trim();
  }
  throw Error(
    `${platformName} 暂不支持从音频文件转写，请使用系统听写或粘贴文字`,
  );
}

export async function openInternetAccounts() {
  if (isMac)
    return exec("open", [
      "x-apple.systempreferences:com.apple.Internet-Accounts-Settings.extension",
    ]);
  if (isWindows)
    return exec(
      "cmd.exe",
      ["/c", "start", "", "ms-settings:emailandaccounts"],
      { windowsHide: true },
    );
  return exec("xdg-open", ["settings://online-accounts"]).catch(
    () => undefined,
  );
}

export async function computer({
  bundle,
  op,
  text = "",
  x = 0,
  y = 0,
  native: nativePath,
}) {
  if (isMac && nativePath) {
    const args =
      op === "type" ? [text] : op === "click" ? [String(x), String(y)] : [];
    return (await exec(nativePath, [op, bundle, ...args])).stdout;
  }
  if (isWindows) {
    const target = bundle;
    if (op === "open") {
      await powershell("Start-Process -FilePath $env:ASSISTANT_TARGET", {
        ASSISTANT_TARGET: target,
      });
      return "已请求打开";
    }
    if (op === "windows") {
      const { stdout } = await powershell(
        "Get-Process | Where-Object { $_.MainWindowTitle } | Select-Object ProcessName,Id,MainWindowTitle | ConvertTo-Json -Compress",
      );
      return stdout.trim() || "[]";
    }
    if (op === "type") {
      await powershell(
        "Add-Type -AssemblyName System.Windows.Forms; [System.Windows.Forms.SendKeys]::SendWait($env:ASSISTANT_TEXT)",
        { ASSISTANT_TEXT: text },
      );
      return "已输入";
    }
    if (op === "new") {
      await powershell(
        "Add-Type -AssemblyName System.Windows.Forms; [System.Windows.Forms.SendKeys]::SendWait('^n')",
      );
      return "已请求新建";
    }
    if (op === "click") {
      const script =
        'Add-Type @\'\nusing System; using System.Runtime.InteropServices;\npublic static class Input { [DllImport("user32.dll")] public static extern bool SetCursorPos(int X, int Y); [DllImport("user32.dll")] public static extern void mouse_event(uint f, uint x, uint y, uint data, UIntPtr extra); }\n\'@; ' +
        "[Input]::SetCursorPos([int]$env:ASSISTANT_X,[int]$env:ASSISTANT_Y); " +
        "[Input]::mouse_event(2,0,0,0,[UIntPtr]::Zero); [Input]::mouse_event(4,0,0,0,[UIntPtr]::Zero)";
      await powershell(script, {
        ASSISTANT_X: String(x),
        ASSISTANT_Y: String(y),
      });
      return "已点击";
    }
  }
  if (process.platform === "linux") {
    if (op === "open") return exec("xdg-open", [bundle]);
    if (op === "windows") return (await exec("wmctrl", ["-l"])).stdout;
    if (op === "type") return exec("xdotool", ["type", "--", text]);
    if (op === "click")
      return exec("xdotool", ["mousemove", String(x), String(y), "click", "1"]);
  }
  throw Error(`${platformName} 不支持此电脑操作`);
}
