use std::{
    collections::HashMap,
    net::IpAddr,
    time::{Duration, Instant},
};

pub struct JoinsMonitor {
    joins: HashMap<IpAddr, Vec<Instant>>,
}

impl JoinsMonitor {
    pub fn new() -> Self {
        Self {
            joins: HashMap::new(),
        }
    }

    pub fn check_and_record(&mut self, host: IpAddr) -> bool {
        let now = Instant::now();
        let timestamps = self.joins.entry(host).or_default();

        let last_30_sec = timestamps
            .iter()
            .take_while(|&&t| now.duration_since(t) < Duration::from_secs(30))
            .count();
        let last_60_sec = timestamps
            .iter()
            .take_while(|&&t| now.duration_since(t) < Duration::from_secs(60))
            .count();
        let last_10_min = timestamps
            .iter()
            .take_while(|&&t| now.duration_since(t) < Duration::from_secs(600))
            .count();

        let pass = last_30_sec < 3 && last_60_sec < 4 && last_10_min < 6;
        if pass {
            timestamps.insert(0, now);
        }
        pass
    }

    pub fn cleanup(&mut self) {
        let now = Instant::now();
        self.joins.retain(|_, v| {
            v.retain(|&t| now.duration_since(t) < Duration::from_secs(3600));
            !v.is_empty()
        });
    }
}
