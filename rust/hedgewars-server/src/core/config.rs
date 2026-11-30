use super::{anteroom::HwAnteroom, bans::BanCollection, room::FixedRoomData, server::HwServer};
use log::*;
use std::{collections::BTreeMap, fs, path::Path};

pub const CONFIG_FILE_NAME: &str = "hedgewars-server.ini";
pub const FIXED_ROOMS_FILE_NAME: &str = "fixed_rooms.yaml";

#[derive(Debug, Clone)]
pub struct ServerConfig {
    pub db_host: String,
    pub db_name: String,
    pub db_login: String,
    pub db_password: String,
    entries: BTreeMap<String, String>,
}

impl ServerConfig {
    pub fn load(server: &mut HwServer, anteroom: &mut HwAnteroom) -> Option<Self> {
        Self::load_from_file(CONFIG_FILE_NAME, server, anteroom)
    }

    pub fn load_from_file(
        path: &str,
        server: &mut HwServer,
        anteroom: &mut HwAnteroom,
    ) -> Option<Self> {
        let content = fs::read_to_string(path).ok()?;
        let entries = parse_ini(&content);

        let db_host = entries.get("dbHost").cloned().unwrap_or_default();
        let db_name = entries.get("dbName").cloned().unwrap_or_default();
        let db_login = entries.get("dbLogin").cloned().unwrap_or_default();
        let db_password = entries.get("dbPassword").cloned().unwrap_or_default();

        if let Some(msg) = entries.get("sv_message") {
            server.set_latest_greeting(msg.clone());
        }
        if let Some(msg_old) = entries.get("sv_messageOld") {
            server.set_old_greeting(msg_old.clone());
        }
        if let Some(proto_str) = entries.get("sv_latestProto") {
            if let Ok(proto) = proto_str.trim().parse::<u16>() {
                server.set_latest_protocol(proto);
            }
        }
        if let Some(bans_str) = entries.get("bans") {
            anteroom.bans = BanCollection::from_haskell_str(bans_str);
        }
        if let Some(record_str) = entries.get("sv_recordUnregisteredReplays") {
            if let Some(val) = parse_bool(record_str) {
                server.set_record_unregistered_replays(val);
            } else {
                warn!(
                    "Invalid sv_recordUnregisteredReplays value '{}', keeping default ({})",
                    record_str,
                    server.record_unregistered_replays()
                );
            }
        }

        let mut cfg = Self {
            db_host,
            db_name,
            db_login,
            db_password,
            entries,
        };
        cfg.save_to_file(path, server, anteroom);
        Some(cfg)
    }

    pub fn save(&mut self, server: &HwServer, anteroom: &HwAnteroom) {
        self.save_to_file(CONFIG_FILE_NAME, server, anteroom);
    }

    pub fn save_to_file(&mut self, path: &str, server: &HwServer, anteroom: &HwAnteroom) {
        self.entries
            .insert("dbHost".to_string(), self.db_host.clone());
        self.entries
            .insert("dbName".to_string(), self.db_name.clone());
        self.entries
            .insert("dbLogin".to_string(), self.db_login.clone());
        self.entries
            .insert("dbPassword".to_string(), self.db_password.clone());
        self.entries.insert(
            "sv_message".to_string(),
            server.latest_greeting().to_string(),
        );
        self.entries.insert(
            "sv_messageOld".to_string(),
            server.old_greeting().to_string(),
        );
        self.entries.insert(
            "sv_latestProto".to_string(),
            server.latest_protocol().to_string(),
        );
        self.entries
            .insert("bans".to_string(), anteroom.bans.to_haskell_str());
        self.entries.insert(
            "sv_recordUnregisteredReplays".to_string(),
            server.record_unregistered_replays().to_string(),
        );

        let content = format_ini(&self.entries);
        if let Err(e) = fs::write(path, content) {
            warn!("Failed to write server config to {}: {}", path, e);
        }
    }

    #[allow(dead_code)]
    pub fn database_url(&self) -> String {
        let host = if self.db_host.is_empty() || self.db_host == "localhost" {
            "127.0.0.1"
        } else {
            &self.db_host
        };
        let login = if self.db_login.is_empty() {
            "hedgewars"
        } else {
            &self.db_login
        };
        let name = if self.db_name.is_empty() {
            "hedgewars"
        } else {
            &self.db_name
        };
        if self.db_password.is_empty() {
            format!("mysql://{}@{}/{}", login, host, name)
        } else {
            format!("mysql://{}:{}@{}/{}", login, self.db_password, host, name)
        }
    }
}

fn parse_bool(val: &str) -> Option<bool> {
    match val.trim().to_ascii_lowercase().as_str() {
        "true" | "1" | "yes" | "on" => Some(true),
        "false" | "0" | "no" | "off" => Some(false),
        _ => None,
    }
}

pub fn parse_ini(content: &str) -> BTreeMap<String, String> {
    let mut map = BTreeMap::new();
    for line in content.lines() {
        if let Some(eq_idx) = line.find('=') {
            let key: String = line[..eq_idx]
                .chars()
                .filter(|c| !c.is_whitespace())
                .collect();
            let val: String = line[eq_idx + 1..]
                .trim_start_matches(|c: char| c.is_whitespace())
                .to_string();
            if !key.is_empty() {
                map.insert(key, val);
            }
        }
    }
    map
}

pub fn format_ini(entries: &BTreeMap<String, String>) -> String {
    let mut out = String::new();
    for (k, v) in entries {
        out.push_str(k);
        out.push_str(" = ");
        out.push_str(v);
        out.push('\n');
    }
    out
}

pub fn load_fixed_rooms_from_file(path: &Path, server: &mut HwServer) -> usize {
    let content = match fs::read_to_string(path) {
        Ok(c) => c,
        Err(e) if e.kind() == std::io::ErrorKind::NotFound => return 0,
        Err(e) => {
            warn!("Failed to read fixed rooms from {}: {}", path.display(), e);
            return 0;
        }
    };

    if content.trim().is_empty() {
        return 0;
    }

    match serde_yaml::from_str::<Vec<FixedRoomData>>(&content) {
        Ok(rooms) => {
            let loaded = server.load_fixed_rooms(rooms);
            if loaded > 0 {
                info!("Loaded {} fixed room(s) from {}", loaded, path.display());
            }
            loaded
        }
        Err(e) => {
            warn!("Failed to parse fixed rooms from {}: {}", path.display(), e);
            0
        }
    }
}

pub fn save_fixed_rooms_to_file(path: &Path, server: &HwServer) {
    let rooms = server.export_fixed_rooms();
    if rooms.is_empty() && !path.exists() {
        return;
    }

    let content = match serde_yaml::to_string(&rooms) {
        Ok(c) => c,
        Err(e) => {
            warn!("Failed to serialize fixed rooms: {}", e);
            return;
        }
    };

    let tmp_path = path.with_file_name(format!(
        "{}.tmp",
        path.file_name()
            .and_then(|n| n.to_str())
            .unwrap_or(FIXED_ROOMS_FILE_NAME)
    ));

    if let Err(e) = fs::write(&tmp_path, &content).and_then(|()| fs::rename(&tmp_path, path)) {
        let _ = fs::remove_file(&tmp_path);
        if let Err(e2) = fs::write(path, &content) {
            warn!(
                "Failed to write fixed rooms to {}: {} (fallback error: {})",
                path.display(),
                e,
                e2
            );
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn test_ini_parse_and_format() {
        let sample = "bans = [BanByIP \"127.177.126.50\" \"60 seconds cooldown after kick\" 2026-10-30 23:40:26.60201646 UTC]\n\
dbHost = localhost\n\
dbLogin = hedgewars\n\
dbName = hedgewars\n\
dbPassword = \n\
sv_latestProto = 59\n\
sv_message = <h2><p align=center><a href=\"https://www.hedgewars.org/\">https://www.hedgewars.org/</a></p></h2>\n\
sv_messageOld = <font color=yellow><h3 align=center>Hedgewars 1.0.0 is out! Please update.</h3><p align=center><a href=https://hedgewars.org/download.html>Download page here</a></font>\n";

        let parsed = parse_ini(sample);
        assert_eq!(parsed.get("dbHost").unwrap(), "localhost");
        assert_eq!(parsed.get("dbPassword").unwrap(), "");
        assert_eq!(parsed.get("sv_latestProto").unwrap(), "59");

        let formatted = format_ini(&parsed);
        assert_eq!(formatted, sample);
    }

    #[test]
    fn test_record_unregistered_replays_config() {
        let dir = std::env::temp_dir().join(format!("hw_cfg_test_{}", std::process::id()));
        fs::create_dir_all(&dir).unwrap();
        let cfg_path = dir.join("hedgewars-server.ini");
        let cfg_str = cfg_path.to_str().unwrap();

        // Missing key defaults to true
        fs::write(&cfg_path, "sv_latestProto = 59\n").unwrap();
        let mut server = HwServer::new(8, 8);
        let mut anteroom = HwAnteroom::new(8);
        assert!(server.record_unregistered_replays());
        let _ = ServerConfig::load_from_file(cfg_str, &mut server, &mut anteroom).unwrap();
        assert!(server.record_unregistered_replays());
        assert!(fs::read_to_string(&cfg_path)
            .unwrap()
            .contains("sv_recordUnregisteredReplays = true"));

        // Explicit false overrides default
        fs::write(&cfg_path, "sv_recordUnregisteredReplays = false\n").unwrap();
        let mut server2 = HwServer::new(8, 8);
        let mut anteroom2 = HwAnteroom::new(8);
        let _ = ServerConfig::load_from_file(cfg_str, &mut server2, &mut anteroom2).unwrap();
        assert!(!server2.record_unregistered_replays());

        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn test_fixed_rooms_load_clamps_and_skips_invalid_entries() {
        let dir = std::env::temp_dir().join(format!("hw_fixed_cfg_test_{}", std::process::id()));
        fs::create_dir_all(&dir).unwrap();
        let path = dir.join("fixed_rooms.yaml");

        let yaml = r#"
- name: ValidRoom
  protocol_number: 60
  registered_only: true
  default_hedgehog_number: 99
  max_teams: 1
  config:
    feature_size: 12
    map_type: "+rnd+"
    map_generator: 0
    maze_size: 0
    seed: "s"
    template: 0
    ammo:
      name: "Default"
      settings: null
    scheme:
      name: "Default"
      settings: []
    script: "Normal"
    theme: "Nature"
    drawn_map: null
- name: ZeroProto
  protocol_number: 0
  config:
    feature_size: 12
    map_type: "+rnd+"
    map_generator: 0
    maze_size: 0
    seed: "s"
    template: 0
    ammo:
      name: "Default"
      settings: null
    scheme:
      name: "Default"
      settings: []
    script: "Normal"
    theme: "Nature"
    drawn_map: null
- name: ValidRoom
  protocol_number: 60
  config:
    feature_size: 12
    map_type: "+rnd+"
    map_generator: 0
    maze_size: 0
    seed: "s"
    template: 0
    ammo:
      name: "Default"
      settings: null
    scheme:
      name: "Default"
      settings: []
    script: "Normal"
    theme: "Nature"
    drawn_map: null
"#;
        fs::write(&path, yaml).unwrap();

        let mut server = HwServer::new(8, 8);
        let loaded = load_fixed_rooms_from_file(&path, &mut server);
        assert_eq!(loaded, 1);
        server.assert_invariants();

        let room = server.find_room("ValidRoom").unwrap();
        assert!(room.is_fixed());
        assert!(room.is_registration_required());
        assert_eq!(room.default_hedgehog_number, 8);
        assert_eq!(room.max_teams, 2);
        assert!(server.find_room("ZeroProto").is_none());

        let _ = fs::remove_dir_all(&dir);
    }
}
