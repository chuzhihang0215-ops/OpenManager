/*
 * Copyright (c) 2026 OpenManager
 * All Rights Reserved.
 */

package me.zhanghai.android.files.util

import android.content.res.Configuration
import android.view.KeyEvent
import kotlin.math.ceil

/** What a key combination does in the text editor. */
enum class EditorShortcut {
    SAVE, FIND, REPLACE, GO_TO_LINE, CLOSE_TAB, NEXT_TAB, PREVIOUS_TAB, UNDO, REDO, ESCAPE;

    /** Holding the key down does it again and again. */
    val isRepeatable: Boolean
        get() = this == UNDO || this == REDO || this == NEXT_TAB || this == PREVIOUS_TAB
}

/** What a key combination does in the file list. */
enum class FileListShortcut {
    COPY, CUT, PASTE, RENAME, DELETE, SEARCH, SWITCH_PANEL, NAVIGATE_UP;

    /** Still makes sense while a file is being picked for another app. */
    val isAllowedWhilePicking: Boolean
        get() = this == SEARCH || this == SWITCH_PANEL || this == NAVIGATE_UP
}

/**
 * Landscape and physical keyboard rules of the file list and the text editor: when the screen is
 * too short for the normal bars, when the editor has room for its folder panel, and what each key
 * does. Plain numbers in and out, so all of it is unit tested. A phone in portrait never matches
 * any of the landscape rules.
 */
object DesktopInputPolicy {
    /** Up to this height a landscape window gets lower bars and rows. */
    const val COMPACT_MAX_HEIGHT_DP = 480
    /** From this width a landscape window has room for the editor's folder panel. */
    const val FOLDER_PANEL_MIN_WIDTH_DP = 600
    private const val FOLDER_PANEL_WIDE_SCREEN_DP = 840

    const val NORMAL_BAR_HEIGHT_DP = 48
    const val COMPACT_BAR_HEIGHT_DP = 36
    const val NORMAL_STATUS_STRIP_HEIGHT_DP = 26
    const val COMPACT_STATUS_STRIP_HEIGHT_DP = 22

    private const val COMPACT_ROW_SAVING_DP = 8
    /** Height of a line of text for each sp of its size, font padding included. */
    private const val LINE_HEIGHT_PER_SP = 1.36f

    private const val UPDATE_DIALOG_WIDTH_FRACTION = 0.92f
    private const val UPDATE_DIALOG_MAX_WIDTH_DP = 760

    private const val WHEEL_ZOOM_STEP_SP = 1f

    fun isLandscape(widthDp: Int, heightDp: Int): Boolean = heightDp > 0 && widthDp > heightDp

    fun isCompactHeight(widthDp: Int, heightDp: Int): Boolean =
        isLandscape(widthDp, heightDp) && heightDp <= COMPACT_MAX_HEIGHT_DP

    fun isCompactHeight(configuration: Configuration): Boolean =
        isCompactHeight(configuration.screenWidthDp, configuration.screenHeightDp)

    fun barHeightDp(compact: Boolean): Int = if (compact) COMPACT_BAR_HEIGHT_DP else NORMAL_BAR_HEIGHT_DP

    /**
     * A file row in a short landscape window: lower, but never so low that its two lines of text
     * (larger with the system's font size) are cut, and never higher than the normal row.
     */
    fun compactRowHeightDp(normalDp: Int, nameSp: Float, descriptionSp: Float, fontScale: Float): Int {
        val textDp = ceil((nameSp + descriptionSp) * LINE_HEIGHT_PER_SP * fontScale).toInt()
        return maxOf(normalDp - COMPACT_ROW_SAVING_DP, textDp).coerceAtMost(normalDp)
    }

    fun isFolderPanelAvailable(widthDp: Int, heightDp: Int): Boolean =
        isLandscape(widthDp, heightDp) && widthDp >= FOLDER_PANEL_MIN_WIDTH_DP

    fun folderPanelWidthDp(screenWidthDp: Int): Int =
        if (screenWidthDp >= FOLDER_PANEL_WIDE_SCREEN_DP) 240 else 200

    /** Width of the update dialog, or null in portrait, where the theme's own width is kept. */
    fun updateDialogWidthDp(screenWidthDp: Int, screenHeightDp: Int): Int? =
        if (isLandscape(screenWidthDp, screenHeightDp)) {
            (screenWidthDp * UPDATE_DIALOG_WIDTH_FRACTION).toInt().coerceAtMost(UPDATE_DIALOG_MAX_WIDTH_DP)
        } else {
            null
        }

    /** A physical keyboard with letters is attached, and not folded away. */
    fun hasHardwareKeyboard(keyboard: Int, hardKeyboardHidden: Int): Boolean =
        keyboard == Configuration.KEYBOARD_QWERTY &&
            hardKeyboardHidden == Configuration.HARDKEYBOARDHIDDEN_NO

    fun hasHardwareKeyboard(configuration: Configuration): Boolean =
        hasHardwareKeyboard(configuration.keyboard, configuration.hardKeyboardHidden)

    /**
     * The editor's symbol bar follows its preference; with a physical keyboard it is hidden unless
     * the user asked for it ([showWithKeyboard], in the editor's menu).
     */
    fun isSymbolBarShown(
        isReadOnly: Boolean,
        showPreference: Boolean,
        hasHardwareKeyboard: Boolean,
        showWithKeyboard: Boolean
    ): Boolean = !isReadOnly && if (hasHardwareKeyboard) showWithKeyboard else showPreference

    /** Font size after turning the mouse wheel by [scroll] with Ctrl held (up is larger). */
    fun wheelZoom(sizeSp: Float, scroll: Float, minSp: Float, maxSp: Float): Float =
        (sizeSp + scroll * WHEEL_ZOOM_STEP_SP).coerceIn(minSp, maxSp)

    /** The open file [step] places after [index], going around at the ends. */
    fun tabAfter(index: Int, count: Int, step: Int): Int =
        if (count <= 0) -1 else (index + step).mod(count)

    // Ctrl + Alt is AltGr on many keyboards, where it types characters: never a shortcut here.
    fun editorShortcut(
        keyCode: Int,
        ctrl: Boolean,
        shift: Boolean,
        alt: Boolean,
        meta: Boolean
    ): EditorShortcut? {
        if (alt || meta) return null
        if (!ctrl) {
            return if (keyCode == KeyEvent.KEYCODE_ESCAPE && !shift) EditorShortcut.ESCAPE else null
        }
        return when (keyCode) {
            KeyEvent.KEYCODE_TAB -> if (shift) EditorShortcut.PREVIOUS_TAB else EditorShortcut.NEXT_TAB
            KeyEvent.KEYCODE_Z -> if (shift) EditorShortcut.REDO else EditorShortcut.UNDO
            else -> if (shift) null else when (keyCode) {
                KeyEvent.KEYCODE_S -> EditorShortcut.SAVE
                KeyEvent.KEYCODE_F -> EditorShortcut.FIND
                KeyEvent.KEYCODE_H -> EditorShortcut.REPLACE
                KeyEvent.KEYCODE_G -> EditorShortcut.GO_TO_LINE
                KeyEvent.KEYCODE_W -> EditorShortcut.CLOSE_TAB
                KeyEvent.KEYCODE_Y -> EditorShortcut.REDO
                else -> null
            }
        }
    }

    fun fileListShortcut(
        keyCode: Int,
        ctrl: Boolean,
        shift: Boolean,
        alt: Boolean,
        meta: Boolean
    ): FileListShortcut? = when {
        shift || meta -> null
        ctrl && alt -> null
        ctrl -> when (keyCode) {
            KeyEvent.KEYCODE_C -> FileListShortcut.COPY
            KeyEvent.KEYCODE_X -> FileListShortcut.CUT
            KeyEvent.KEYCODE_V -> FileListShortcut.PASTE
            KeyEvent.KEYCODE_F -> FileListShortcut.SEARCH
            else -> null
        }
        alt -> if (keyCode == KeyEvent.KEYCODE_DPAD_LEFT) FileListShortcut.NAVIGATE_UP else null
        else -> when (keyCode) {
            KeyEvent.KEYCODE_F2 -> FileListShortcut.RENAME
            KeyEvent.KEYCODE_FORWARD_DEL -> FileListShortcut.DELETE
            KeyEvent.KEYCODE_TAB -> FileListShortcut.SWITCH_PANEL
            KeyEvent.KEYCODE_DEL -> FileListShortcut.NAVIGATE_UP
            else -> null
        }
    }
}
