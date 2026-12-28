#include "hb_win_form.h"
#include <wchar.h>

static const wchar_t focus_property[] = L"HarborEditorPreviousFocus";

void hb_win_form_begin(HWND form)
{
    HWND owner = GetWindow(form, GW_OWNER);
    HWND focus = GetFocus();
    if (owner && focus && (focus == owner || IsChild(owner, focus)))
        SetPropW(form, focus_property, focus);
    if (owner) EnableWindow(owner, FALSE);
}

void hb_win_form_end(HWND form)
{
    HWND owner = GetWindow(form, GW_OWNER);
    HWND focus = (HWND)RemovePropW(form, focus_property);
    if (!IsWindow(owner)) return;
    EnableWindow(owner, TRUE);
    SetForegroundWindow(owner);
    if (IsWindow(focus) && (focus == owner || IsChild(owner, focus)) &&
        IsWindowVisible(focus) && IsWindowEnabled(focus)) SetFocus(focus);
}

BOOL hb_win_form_key(MSG *message)
{
    if (message->message < WM_KEYFIRST || message->message > WM_KEYLAST)
        return FALSE;
    HWND root = GetAncestor(message->hwnd, GA_ROOT);
    wchar_t name[64];
    if (!root || !IsWindowEnabled(root) || !GetClassNameW(root, name, 64))
        return FALSE;
    if (wcscmp(name, L"HarborHostForm") && wcscmp(name, L"HarborKeyForm") &&
        wcscmp(name, L"HarborSnippetForm") && wcscmp(name,L"HarborForwardForm")) return FALSE;
    /* A multiline EDIT requests Tab as text even when the surrounding window
     * uses dialog navigation. Keep Tab/Shift+Tab in the editor focus sequence;
     * Return still reaches the edit to insert a newline. */
    wchar_t control[32];
    if (message->message == WM_KEYDOWN && message->wParam == VK_TAB &&
        !(GetKeyState(VK_CONTROL) & 0x8000) && !(GetKeyState(VK_MENU) & 0x8000) &&
        GetClassNameW(message->hwnd, control, 32) && !_wcsicmp(control, L"Edit") &&
        (GetWindowLongPtrW(message->hwnd, GWL_STYLE) & ES_MULTILINE)) {
        HWND next = GetNextDlgTabItem(root, message->hwnd,
                                     (GetKeyState(VK_SHIFT) & 0x8000) != 0);
        if (next) SetFocus(next);
        return TRUE;
    }
    /* These editors are ordinary top-level windows, not dialog procedures.
     * Activate the focused push button explicitly instead of letting the
     * dialog manager choose the editor's default Save button. */
    if (message->message == WM_KEYDOWN && message->wParam == VK_RETURN &&
        GetClassNameW(message->hwnd, control, 32) && !_wcsicmp(control, L"Button")) {
        LONG_PTR style = GetWindowLongPtrW(message->hwnd, GWL_STYLE) & BS_TYPEMASK;
        if (style == BS_PUSHBUTTON || style == BS_DEFPUSHBUTTON || style == BS_OWNERDRAW) {
            if (!(message->lParam & (1L << 30))) SendMessageW(message->hwnd, BM_CLICK, 0, 0);
            return TRUE;
        }
    }
    /* IsDialogMessage honors WM_GETDLGCODE from edits and combo boxes:
     * multiline Enter inserts a newline; Escape first dismisses a dropdown. */
    return IsDialogMessageW(root, message);
}
