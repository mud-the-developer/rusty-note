use super::*;

fn span(start: usize, len: usize, bold: bool, italic: bool) -> Value {
    json!({"start":start,"len":len,"bold":bold,"italic":italic})
}

#[test]
fn korean_utf16_snapshot_noop_replacement_and_cancel_preserve_exact_bytes() {
    let (mut m, path) = setup(false);
    let before = "\u{feff}한 __굵게😀__ _기울임_ 한 é\r\n\r\n```text\r\nraw\r\n```\r\n\r\n끝\r\n";
    fs::write(&path, before).unwrap();
    m.open(&path).unwrap();
    let initial = request(&mut m, json!({"cmd":"begin","block":0})).unwrap();
    assert_eq!(initial["text"], "한 굵게😀 기울임 한 é");
    assert_eq!(
        initial["styles"],
        json!([
            span(0, 2, false, false),
            span(2, 4, true, false),
            span(6, 1, false, false),
            span(7, 3, false, true),
            span(10, 7, false, false)
        ])
    );
    let orig_update = json!({"cmd":"update","text":initial["text"],"styles":initial["styles"]});
    request(&mut m, orig_update.clone()).unwrap();
    assert_eq!(m.text(), before);
    assert!(!m.dirty());
    assert!(m.draft.is_none());
    let mut style_only = orig_update.clone();
    style_only["styles"][1]["bold"] = json!(false);
    request(&mut m, style_only).unwrap();
    assert!(m.dirty());
    assert!(m.text().starts_with("\u{feff}한 굵게😀 "));
    request(&mut m, orig_update.clone()).unwrap();
    assert_eq!(m.text(), before);
    let composed = "한 조합😀 기울임 한 é";
    request(
        &mut m,
        json!({"cmd":"update","text":composed,"styles":initial["styles"]}),
    )
    .unwrap();
    assert!(m.dirty());
    assert!(m.text().starts_with("\u{feff}한 **조합😀**"));
    assert!(
        m.text()
            .ends_with("\r\n\r\n```text\r\nraw\r\n```\r\n\r\n끝\r\n")
    );
    assert_eq!(fs::read_to_string(&path).unwrap(), before);
    request(&mut m, orig_update).unwrap();
    assert_eq!(m.text(), before);
    assert!(!m.dirty());
}

#[test]
fn rejected_style_coordinates_and_unprojectable_input_block_save_and_copy() {
    let (mut m, path) = setup(false);
    let before = fs::read_to_string(&path).unwrap();
    let body = request(&mut m, json!({"cmd":"begin","block":0})).unwrap();
    for malformed in [
        json!(null),
        json!([]),
        json!([span(0, 1, false, false), span(1, 1, false, false)]),
        json!([span(1, 1, false, false)]),
        json!([span(0, 3, false, false)]),
    ] {
        assert!(
            request(
                &mut m,
                json!({"cmd":"update","text":"😀","styles":malformed})
            )
            .is_err()
        );
        assert!(m.command(Command::Save).is_err());
        assert!(
            request(
                &mut m,
                json!({"cmd":"export_copy","path":path.with_file_name("no.md")})
            )
            .is_err()
        );
        assert_eq!(m.text(), before);
    }
    assert!(
        request(
            &mut m,
            json!({"cmd":"update","text":"\u{fffc}","styles":[span(0,1,false,false)]})
        )
        .is_err()
    );
    request(
        &mut m,
        json!({"cmd":"update","text":body["text"],"styles":body["styles"]}),
    )
    .unwrap();
    assert!(!m.dirty());
    m.command(Command::Save).unwrap();
    assert_eq!(fs::read_to_string(&path).unwrap(), before);
    let raw = request(&mut m, json!({"cmd":"begin","block":null})).unwrap();
    assert!(raw.get("styles").is_none());
    assert!(raw["text"].as_str().unwrap().contains("\r\n"));
    assert!(request(&mut m, json!({"cmd":"update","text":"raw","styles":[]})).is_err());
}

#[test]
fn list_continuations_and_neighbor_use_source_identity_across_a_split() {
    let (mut m, path) = setup(false);
    let source =
        "\u{feff}# Start\r\n\r\n- [x] first\r\n\r\n```\r\nuneditable\r\n```\r\n\r\nEnd\r\n";
    fs::write(&path, source).unwrap();
    m.open(&path).unwrap();
    assert_eq!(m.view()["blocks"][1]["prefix"], 3);
    let input = request(&mut m, json!({"cmd":"begin","block":1})).unwrap();
    assert_eq!(input["text"], "first");
    assert_eq!(input["newline"], "\r\n");
    request(
        &mut m,
        json!({"cmd":"update","text":"첫째\n둘째","styles":[span(0,5,false,false)]}),
    )
    .unwrap();
    assert_eq!(
        m.text(),
        source.replace("[x] first", "[x] 첫째\r\n- [ ] 둘째")
    );
    let view = m.view();
    let next = request(&mut m, json!({"cmd":"neighbor","next":true})).unwrap();
    let i = next["block"].as_u64().unwrap() as usize;
    assert_eq!(view["blocks"][i]["text"], "End");
    assert_eq!(
        request(&mut m, json!({"cmd":"neighbor","next":false})).unwrap()["block"],
        0
    );
    assert_eq!(view["blocks"][i - 1]["editable"], false);
    assert!(request(&mut m, json!({"cmd":"begin","block":i-1})).is_err());
}

#[test]
fn hard_breaks_are_lf_in_the_projected_control_only() {
    let (mut m, path) = setup(false);
    let source = "a  \r\nb\r\n";
    fs::write(&path, source).unwrap();
    m.open(&path).unwrap();
    let input = request(&mut m, json!({"cmd":"begin","block":0})).unwrap();
    assert_eq!(input["text"], "a\nb");
    request(
        &mut m,
        json!({"cmd":"update","text":input["text"],"styles":input["styles"]}),
    )
    .unwrap();
    assert_eq!(m.text(), source);
    assert!(m.draft.is_none());
}
