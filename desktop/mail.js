// Run by /usr/bin/osascript -l JavaScript. No model or user text is executed.
function run(argv) {
  const mail = Application("com.apple.mail");
  const inbox = mail.inbox.messages;
  const action = argv[0];
  function summary(message) {
    return {
      id: message.id(),
      subject: message.subject() || "(无主题)",
      sender: message.sender() || "",
      received: message.dateReceived().getTime(),
      read: message.readStatus(),
      flagged: message.flaggedStatus(),
    };
  }
  if (action === "list") {
    const rows = [];
    const count = Math.min(50, inbox.length);
    for (let i = 0; i < count; i++) rows.push(summary(inbox[i]));
    return JSON.stringify(rows);
  }
  const message = inbox.byId(Number(argv[1]));
  if (!message.exists()) throw Error("邮件已移出收件箱，请刷新");
  switch (action) {
    case "original":
    case "body": {
      const item = summary(message);
      item.body = String(message.content()).slice(0, 60000);
      return JSON.stringify(item);
    }
    case "flag":
      message.flaggedStatus = argv[2] === "true";
      break;
    case "read":
      message.readStatus = argv[2] === "true";
      break;
    case "reply":
      mail.reply(message, { openingWindow: true });
      mail.activate();
      return JSON.stringify({ opened: true });
    default:
      throw Error("未知邮件操作");
  }
  return JSON.stringify(summary(message));
}
