import { tr } from "./i18n";
import { useState } from "react";

export function ImapFields({
  provider,
  savedHost,
}: {
  provider: string;
  savedHost?: string;
}) {
  const [host, setHost] = useState(savedHost ?? "");
  return (
    <>
      {provider === "自定义 IMAP" && (
        <label>
          {tr("IMAP 主机 · TLS 993")}
          <input
            required
            name="host"
            placeholder="imap.example.com"
            maxLength={253}
            autoCapitalize="none"
            spellCheck={false}
            readOnly={savedHost !== undefined}
            value={host}
            onChange={(e) => setHost(e.target.value)}
          />
        </label>
      )}
      <label>
        {tr("应用专用密码或邮箱授权码")}
        <input
          key={host}
          required
          name="password"
          type="password"
          autoComplete="new-password"
          maxLength={1024}
        />
      </label>
    </>
  );
}
