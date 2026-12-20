//! Core 层传输无关事件总线。
//!
//! 现有引擎通过 `WebSocketManager::send_if_subscribed` 发布 `TaskEvent`。
//! 我们在此处旁路一份到 `broadcast` 总线：
//! - WebSocket 适配器继续按连接订阅/节流，行为不变；
//! - FFI 桥按 `CoreEventEnvelope.seq` 顺序消费，界面销毁重建后可重连；
//! - 没有任何 WebSocket 连接时事件同样会进入总线（移动端只有 FFI 订阅者）。
//!
//! 注意：`broadcast` 在慢消费者落后超过缓冲容量时会返回 `Lagged(n)`。
//! 订阅方必须把它当作"中间事件丢了，需要重新拉取快照"的信号，而不是静默忽略。

use crate::server::events::TaskEvent;
use serde::{Deserialize, Serialize};
use std::sync::atomic::{AtomicU64, Ordering};
use tokio::sync::broadcast;

/// 总线环形缓冲容量。任务进度事件经过 WS 管理器节流后频率已受控，
/// 2048 条足以覆盖界面短时间重建期间的事件量；超出时订阅方会收到 Lagged。
pub const CORE_EVENT_BUFFER_CAPACITY: usize = 2048;

/// 带单调递增序号的事件信封。
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct CoreEventEnvelope {
    /// 从 1 开始单调递增；用于订阅方检测空洞/对齐快照。
    pub seq: u64,
    /// 事件负载（沿用现有统一事件模型）。
    pub event: TaskEvent,
}

/// 进程内事件总线。Clone 共享同一个底层弧。
#[derive(Debug, Clone)]
pub struct CoreEventBus {
    tx: broadcast::Sender<CoreEventEnvelope>,
    seq: std::sync::Arc<AtomicU64>,
}

impl Default for CoreEventBus {
    fn default() -> Self {
        Self::new()
    }
}

impl CoreEventBus {
    pub fn new() -> Self {
        let (tx, _rx) = broadcast::channel(CORE_EVENT_BUFFER_CAPACITY);
        Self {
            tx,
            seq: std::sync::Arc::new(AtomicU64::new(0)),
        }
    }

    /// 发布事件，返回分配的序号。
    ///
    /// 没有订阅者时 `send` 会返回 Err，这是正常情况，直接忽略。
    pub fn publish(&self, event: TaskEvent) -> u64 {
        let seq = self.seq.fetch_add(1, Ordering::SeqCst) + 1;
        let _ = self.tx.send(CoreEventEnvelope { seq, event });
        seq
    }

    /// 订阅事件流。`Lagged` 需由调用方处理为"重拉快照"。
    pub fn subscribe(&self) -> broadcast::Receiver<CoreEventEnvelope> {
        self.tx.subscribe()
    }

    /// 最近一次已发布事件的序号（尚未发布过为 0）。
    pub fn latest_seq(&self) -> u64 {
        self.seq.load(Ordering::SeqCst)
    }

    /// 当前活跃订阅者数量（诊断/测试用）。
    pub fn subscriber_count(&self) -> usize {
        self.tx.receiver_count()
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::server::events::{AccountEvent, TaskEvent};

    fn switched(uid: Option<u64>) -> TaskEvent {
        TaskEvent::Account(AccountEvent::Switched {
            new_active_uid: uid,
        })
    }

    #[test]
    fn seq_starts_at_one_and_is_monotonic() {
        let bus = CoreEventBus::new();
        assert_eq!(bus.latest_seq(), 0);
        assert_eq!(bus.publish(switched(Some(1))), 1);
        assert_eq!(bus.publish(switched(Some(2))), 2);
        assert_eq!(bus.latest_seq(), 2);
    }

    #[tokio::test]
    async fn subscriber_receives_events_in_order() {
        let bus = CoreEventBus::new();
        let mut rx = bus.subscribe();

        bus.publish(switched(Some(11)));
        bus.publish(switched(Some(22)));

        let first = rx.recv().await.unwrap();
        let second = rx.recv().await.unwrap();
        assert_eq!(first.seq, 1);
        assert_eq!(second.seq, 2);
        match second.event {
            TaskEvent::Account(AccountEvent::Switched { new_active_uid }) => {
                assert_eq!(new_active_uid, Some(22));
            }
            other => panic!("unexpected event: {other:?}"),
        }
    }

    #[tokio::test]
    async fn publish_without_subscribers_still_advances_seq() {
        let bus = CoreEventBus::new();
        let seq = bus.publish(switched(None));
        assert_eq!(seq, 1);
        assert_eq!(bus.subscriber_count(), 0);
        let mut rx = bus.subscribe();
        bus.publish(switched(Some(5)));
        let got = rx.recv().await.unwrap();
        assert_eq!(got.seq, 2);
    }

    #[tokio::test]
    async fn lagging_subscriber_is_notified() {
        let bus = CoreEventBus::new();
        let mut rx = bus.subscribe();
        for i in 0..(CORE_EVENT_BUFFER_CAPACITY as u64 + 8) {
            bus.publish(switched(Some(i)));
        }
        let err = rx.recv().await.expect_err("receiver should lag");
        match err {
            broadcast::error::RecvError::Lagged(skipped) => assert!(skipped >= 8),
            other => panic!("unexpected recv error: {other:?}"),
        }
    }
}
