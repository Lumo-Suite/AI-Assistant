# 个人 AI 助理调研与取舍

2026 年 12 月 14 日。目标是让离开电脑后的收集、确认和跟进有完整流程。以下区分项目自述、产品收录与个别社区经验，未将收录数量视作需求强度。

| 可核实资料 | 观察 | 产品决定 |
| --- | --- | --- |
| [Futurepedia 个人助理目录](https://www.futurepedia.io/ai-tools/personal-assistant) 与 [邮件助理目录](https://www.futurepedia.io/ai-tools/email-assistant) | 规划、写作、研究和日常任务并存。邮件类覆盖分流、草拟与跟进 | 先做跨场景的「事项到草稿到清单」，移动端暂不保存邮箱授权 |
| [Todoist 快速添加](https://www.todoist.com/help/articles/use-quick-add-in-todoist-va4Lhpzz) | 快速录入时可识别日期 | 日期可预览，识别范围限于明确的中文日期前缀，保留手改入口 |
| [TripIt](https://www.tripit.com/web/free) | 将收件箱行程聚合为跨设备可访问的旅行计划 | 本版支持行前清单，下一步是从桌面单独下发行程摘要 |
| [Personal AI Infrastructure](https://github.com/danielmiessler/Personal_AI_Infrastructure) | 首次使用只问少量关键问题，其他功能按需开启 | 首屏可直接记录，只有使用电脑能力时才配对 |
| [Screenpipe](https://github.com/mediar-ai/screenpipe) | 项目自述将离线采集检索与云端服务区分，属于源码可见项目 | 手机本地清单独立运作，只有明确发送的草稿才交给模型 |
| [GPT Researcher](https://github.com/assafelovic/gpt-researcher) 与 [CrewAI](https://github.com/crewAIInc/crewAI) | 前者支持结合本地资料研究，后者支持带状态的多步流程 | 保留项目任务进度和审批，后续为旅行建议和邮件提取补原文依据 |
| [Hacker News 的 Clawdbot 讨论](https://news.ycombinator.com/item?id=46760237) | 有参与者肯定远程消息、定时任务和连续性，同时担心目录访问范围 | 个人问答关闭项目与技能工具。项目模式继续使用选定目录、差异审阅和电脑端测试确认 |

## 后续优先级

1. 首先在 iOS 和 Android 真机验证扫码权限、网络切换和应用挂起恢复。测试重复确认和任务取消后不会写入。补本地提醒与重启恢复，覆盖时区变化。
2. 增加单向发送行程和邮件跟进摘要。发送前展示字段，可排除原文和附件。以来源编号去重，酒店取消或航班变更时更新旧条目。断网可读，显示最后更新时间。
3. 增加授权后的日历冲突检测与改期建议。将预订、付款、发送邮件独立成可核对的确认步骤，以服务商回执判断成功。

## 调研限制

Reddit 的 r/LocalLLaMA、r/AI_Agents、r/selfhosted 与 r/productivity 请求多次被重置，公开存档检索超时。Product Hunt、AlternativeTo 等页面返回访问限制。未引用这些页面中的评论、评分或排名。后续需要补充可复核的原帖，重点关注离线可靠性、误执行与跨设备同步。
