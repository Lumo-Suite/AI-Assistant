// Synthetic output of archived iOS simulator models. See plan 26.1.
// Group identical outputs only for this dataset. Preserve the original JSON
// independently of current model constructors and serialization defaults.
const _entries =
    r'[{"id":"entry-1","title":"核对机票","date":"2026-01-31T00:00:00.000","done":false},{"id":"entry-2","title":"已报销","date":"2026-01-31T00:00:00.000","done":true}]';
const _automation =
    r'{"entries":[{"id":"entry-1","title":"核对机票","date":"2026-01-31T00:00:00.000","done":false},{"id":"entry-2","title":"已报销","date":"2026-01-31T00:00:00.000","done":true}],"workflows":{"rules":[]}}';
const releasedFormats = [
  (
    versions: '17',
    count: 2,
    agenda: _entries,
    ledger: r'{"items":[{"date":"2026-01-31","cents":500000,"category":"工资","note":"一月","id":"salary"},{"date":"2026-01-31","cents":-2530,"category":"餐饮","note":"餐费","id":"meal"}],"budgets":{"2026-01":123456},"positions":[{"id":"cash","kind":"asset","name":"储蓄","cents":505050,"date":"2026-01-31","paid":0,"period":1,"anchor":31,"paused":false},{"id":"card","kind":"card","name":"信用卡","cents":30500,"date":"2026-01-31","paid":10000,"period":1,"anchor":31,"paused":false}],"history":[]}',
  ),
  (
    versions: '18',
    count: 3,
    agenda: _entries,
    ledger: r'{"items":[{"date":"2026-01-31","cents":500000,"category":"工资","note":"一月","id":"salary"},{"date":"2026-01-31","cents":-2530,"category":"餐饮","note":"餐费","id":"meal"},{"date":"2026-01-31","cents":-6000,"category":"购物","note":"退货","refunds":[{"cents":1200,"date":"2026-01-31","arrived":true}],"id":"shop"}],"budgets":{"2026-01":123456},"positions":[{"id":"cash","kind":"asset","name":"储蓄","cents":505050,"date":"2026-01-31","paid":0,"period":1,"anchor":31,"paused":false},{"id":"card","kind":"card","name":"信用卡","cents":30500,"date":"2026-01-31","paid":10000,"period":1,"anchor":31,"paused":false}],"history":[]}',
  ),
  (
    versions: '19',
    count: 4,
    agenda: _entries,
    ledger: r'{"items":[{"date":"2026-01-31","cents":500000,"category":"工资","note":"一月","id":"salary"},{"date":"2026-01-31","cents":-2530,"category":"餐饮","note":"餐费","id":"meal"},{"date":"2026-01-31","cents":-6000,"category":"购物","note":"退货","refunds":[{"cents":1200,"date":"2026-01-31","arrived":true}],"id":"shop"},{"date":"2026-01-31","cents":-2000,"category":"交通","note":"出租车","voucher":{"number":"T001","date":"2026-01-31","merchant":"出行","project":"","status":"draft"},"proofs":[{"id":"proof","date":"2026-01-31","note":"核对","reference":"A123"}],"id":"taxi"}],"budgets":{"2026-01":123456},"positions":[{"id":"cash","kind":"asset","name":"储蓄","cents":505050,"date":"2026-01-31","paid":0,"period":1,"anchor":31,"paused":false},{"id":"card","kind":"card","name":"信用卡","cents":30500,"date":"2026-01-31","paid":10000,"period":1,"anchor":31,"paused":false}],"history":[]}',
  ),
  (
    versions: '20',
    count: 4,
    agenda: _entries,
    ledger: r'{"items":[{"date":"2026-01-31","cents":500000,"category":"工资","note":"一月","id":"salary"},{"date":"2026-01-31","cents":-2530,"category":"餐饮","note":"餐费","id":"meal"},{"date":"2026-01-31","cents":-6000,"category":"购物","note":"退货","refunds":[{"cents":1200,"date":"2026-01-31","arrived":true}],"id":"shop"},{"date":"2026-01-31","cents":-2000,"category":"交通","note":"出租车","voucher":{"number":"T001","date":"2026-01-31","merchant":"出行","project":"","status":"draft"},"proofs":[{"id":"proof","date":"2026-01-31","note":"核对","reference":"A123"}],"id":"taxi"}],"budgets":{"2026-01":123456},"positions":[{"id":"cash","kind":"asset","name":"储蓄","cents":505050,"date":"2026-01-31","paid":0,"period":1,"anchor":31,"paused":false},{"id":"card","kind":"card","name":"信用卡","cents":30500,"date":"2026-01-31","paid":10000,"period":1,"anchor":31,"paused":false}],"history":[],"households":{"2026-01":{"members":["A","B"],"budget":65000,"payers":{"meal":"A"}}}}',
  ),
  (
    versions: '21-61',
    count: 4,
    agenda: _automation,
    ledger: r'{"items":[{"date":"2026-01-31","cents":500000,"category":"工资","note":"一月","id":"salary"},{"date":"2026-01-31","cents":-2530,"category":"餐饮","note":"餐费","id":"meal"},{"date":"2026-01-31","cents":-6000,"category":"购物","note":"退货","refunds":[{"cents":1200,"date":"2026-01-31","arrived":true}],"id":"shop"},{"date":"2026-01-31","cents":-2000,"category":"交通","note":"出租车","voucher":{"number":"T001","date":"2026-01-31","merchant":"出行","project":"","status":"draft"},"proofs":[{"id":"proof","date":"2026-01-31","note":"核对","reference":"A123"}],"id":"taxi"}],"budgets":{"2026-01":123456},"positions":[{"id":"cash","kind":"asset","name":"储蓄","cents":505050,"date":"2026-01-31","paid":0,"period":1,"anchor":31,"paused":false},{"id":"card","kind":"card","name":"信用卡","cents":30500,"date":"2026-01-31","paid":10000,"period":1,"anchor":31,"paused":false}],"history":[],"households":{"2026-01":{"members":["A","B"],"budget":65000,"payers":{"meal":"A"}}}}',
  ),
];
