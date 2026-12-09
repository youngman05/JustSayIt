package com.example.just_say_it_mobile

import android.content.Context
import android.view.KeyEvent
import android.view.View
import android.view.ViewGroup
import android.view.inputmethod.EditorInfo
import android.view.inputmethod.InputConnection
import android.view.inputmethod.InputConnectionWrapper
import android.view.inputmethod.InputMethodManager
import android.widget.FrameLayout
import io.flutter.embedding.android.FlutterView

/**
 * An opt-in IME focus proxy. Flutter still owns the editable state and its
 * InputConnection; only explicit submit actions are intercepted.
 *
 * FlutterActivity creates its FlutterView internally, without an input-connection
 * factory hook. Keeping that view intact also preserves engine/surface ownership.
 */
class KeyboardSendInputProxy(
    context: Context,
    private val flutterView: FlutterView,
    private val onSubmit: (String) -> Unit,
) : FrameLayout(context) {
    var sendEnabled: Boolean = false
        private set

    private var capturedEnterDown: Long? = null

    init {
        descendantFocusability = ViewGroup.FOCUS_AFTER_DESCENDANTS
    }

    fun setSendEnabled(enabled: Boolean) {
        if (sendEnabled == enabled) return
        sendEnabled = enabled
        capturedEnterDown = null
        val inputManager =
            context.getSystemService(Context.INPUT_METHOD_SERVICE) as InputMethodManager
        if (enabled) {
            // TextInputPlugin requests focus/showSoftInput on FlutterView. The
            // proxy remains the actual focused editor while checkInputConnectionProxy
            // permits Flutter's existing IME calls on that child.
            isFocusableInTouchMode = true
            isFocusable = true
            descendantFocusability = ViewGroup.FOCUS_BLOCK_DESCENDANTS
            requestFocus()
            inputManager.restartInput(this)
        } else {
            descendantFocusability = ViewGroup.FOCUS_AFTER_DESCENDANTS
            isFocusableInTouchMode = false
            isFocusable = false
            flutterView.requestFocus()
            inputManager.restartInput(flutterView)
        }
    }

    override fun onCheckIsTextEditor(): Boolean = sendEnabled

    override fun checkInputConnectionProxy(view: View): Boolean =
        view === flutterView || super.checkInputConnectionProxy(view)

    override fun onCreateInputConnection(outAttrs: EditorInfo): InputConnection? {
        val original = flutterView.onCreateInputConnection(outAttrs) ?: return null
        return object : InputConnectionWrapper(original, false) {
            override fun performEditorAction(actionCode: Int): Boolean {
                if (sendEnabled && actionCode in SUBMIT_ACTIONS) {
                    // Process earlier commit/composing updates before notifying Dart.
                    // No content is inspected or rewritten.
                    post { if (sendEnabled) onSubmit("editor_action:$actionCode") }
                    return true
                }
                return super.performEditorAction(actionCode)
            }

            override fun sendKeyEvent(event: KeyEvent): Boolean {
                if (interceptEnter(event)) return true
                return super.sendKeyEvent(event)
            }
        }
    }

    override fun dispatchKeyEvent(event: KeyEvent): Boolean {
        if (interceptEnter(event)) return true
        // The proxy owns Android focus while Flutter owns all logical key handling.
        return if (sendEnabled) flutterView.dispatchKeyEvent(event)
        else super.dispatchKeyEvent(event)
    }

    private fun interceptEnter(event: KeyEvent): Boolean {
        if (!sendEnabled ||
            (event.keyCode != KeyEvent.KEYCODE_ENTER &&
                event.keyCode != KeyEvent.KEYCODE_NUMPAD_ENTER)
        ) return false
        when (event.action) {
            KeyEvent.ACTION_DOWN -> {
                if (event.repeatCount == 0 && capturedEnterDown != event.downTime) {
                    capturedEnterDown = event.downTime
                    post { if (sendEnabled) onSubmit("enter_key") }
                }
                return true
            }
            KeyEvent.ACTION_UP -> {
                capturedEnterDown = null
                return true
            }
            else -> return false
        }
    }

    private companion object {
        val SUBMIT_ACTIONS = setOf(
            EditorInfo.IME_ACTION_NONE, // Flutter maps this explicit action to newline.
            EditorInfo.IME_ACTION_UNSPECIFIED,
            EditorInfo.IME_ACTION_SEND,
            EditorInfo.IME_ACTION_DONE,
        )
    }
}
