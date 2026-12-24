//! C interface to Harper (https://github.com/automattic/harper), the offline grammar
//! checker, for Pluck. Text in, JSON lints out; nothing leaves the process.

use std::ffi::{c_char, CStr, CString};
use std::panic::{catch_unwind, AssertUnwindSafe};
use std::sync::{Mutex, OnceLock};

use harper_core::linting::{LintGroup, Linter, Suggestion};
use harper_core::spell::FstDictionary;
use harper_core::{Dialect, Document};
use serde::Serialize;

#[derive(Serialize)]
struct FfiSuggestion {
    /// "replace", "insert_after" or "remove".
    kind: &'static str,
    text: String,
}

#[derive(Serialize)]
struct FfiLint {
    /// UTF-16 offsets into the input, matching NSString / Accessibility ranges.
    start: usize,
    end: usize,
    kind: String,
    message: String,
    problem: String,
    suggestions: Vec<FfiSuggestion>,
}

struct State {
    dialect: Dialect,
    linter: LintGroup,
}

fn state() -> &'static Mutex<Option<State>> {
    static STATE: OnceLock<Mutex<Option<State>>> = OnceLock::new();
    STATE.get_or_init(|| Mutex::new(None))
}

fn dialect_from(code: u32) -> Dialect {
    match code {
        2 => Dialect::Canadian,
        3 => Dialect::Australian,
        4 => Dialect::British,
        5 => Dialect::Indian,
        _ => Dialect::American,
    }
}

fn lint(text: &str, dialect: Dialect) -> Vec<FfiLint> {
    let mut guard = state().lock().unwrap_or_else(|poisoned| {
        // An earlier check panicked part-way and may have left the linter inconsistent.
        state().clear_poison();
        let mut guard = poisoned.into_inner();
        *guard = None;
        guard
    });
    if guard.as_ref().map(|s| s.dialect != dialect).unwrap_or(true) {
        *guard = Some(State { dialect, linter: LintGroup::new_curated(FstDictionary::curated(), dialect) });
    }
    let state = guard.as_mut().expect("linter initialised");

    let chars: Vec<char> = text.chars().collect();
    // utf16[i] = UTF-16 offset of char i.
    let mut utf16 = Vec::with_capacity(chars.len() + 1);
    let mut offset = 0;
    for c in &chars {
        utf16.push(offset);
        offset += c.len_utf16();
    }
    utf16.push(offset);

    let document = Document::new_plain_english_curated(text);
    state
        .linter
        .lint(&document)
        .into_iter()
        .filter(|lint| lint.span.end <= chars.len() && lint.span.start <= lint.span.end)
        .map(|lint| FfiLint {
            start: utf16[lint.span.start],
            end: utf16[lint.span.end],
            kind: format!("{:?}", lint.lint_kind),
            problem: chars[lint.span.start..lint.span.end].iter().collect(),
            message: lint.message.clone(),
            suggestions: lint
                .suggestions
                .iter()
                .map(|suggestion| match suggestion {
                    Suggestion::ReplaceWith(replacement) => FfiSuggestion { kind: "replace", text: replacement.iter().collect() },
                    Suggestion::InsertAfter(insertion) => FfiSuggestion { kind: "insert_after", text: insertion.iter().collect() },
                    Suggestion::Remove => FfiSuggestion { kind: "remove", text: String::new() },
                })
                .collect(),
        })
        .collect()
}

/// Lints UTF-8 `text` and returns a JSON array of lints, or null on failure.
/// `dialect`: 1 American, 2 Canadian, 3 Australian, 4 British, 5 Indian.
/// Free the result with `harper_free_string`.
#[no_mangle]
pub extern "C" fn harper_lint_json(text: *const c_char, dialect: u32) -> *mut c_char {
    if text.is_null() {
        return std::ptr::null_mut();
    }
    let result = catch_unwind(AssertUnwindSafe(|| {
        let input = unsafe { CStr::from_ptr(text) }.to_str().ok()?;
        let lints = lint(input, dialect_from(dialect));
        let json = serde_json::to_string(&lints).ok()?;
        CString::new(json).ok()
    }));
    match result {
        Ok(Some(json)) => json.into_raw(),
        _ => std::ptr::null_mut(),
    }
}

#[no_mangle]
pub extern "C" fn harper_free_string(string: *mut c_char) {
    if !string.is_null() {
        unsafe { drop(CString::from_raw(string)) };
    }
}
