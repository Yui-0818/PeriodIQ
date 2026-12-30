/*
 * Copyright (c) 2026 Yui_0818 (aaaj6719@gmail.com)
 * Licensed under the PolyForm Noncommercial License 1.0.0.
 * Commercial use is prohibited without separate written authorization.
 * See LICENSE and COMMERCIAL.md in the repository root.
 */

package io.github.yui0818.periodiq

/**
 * 100% privacy-neutral trilingual notification strings matching
 * `NeutralReminderCopy.forLocale` and `neutralTitleForLocale` in Dart.
 *
 * Strictly contains zero physiological, menstrual, or health semantics.
 */
object ReminderStrings {
    data class Copy(
        val title: String,
        val body: String,
    )

    fun normalizeLocale(localeCode: String?): String {
        val norm = localeCode?.trim()?.lowercase().orEmpty()
        return when {
            norm.startsWith("zh") -> "zh-CN"
            norm.startsWith("es") -> "es"
            else -> "en"
        }
    }

    fun channelName(localeCode: String): String {
        return when (normalizeLocale(localeCode)) {
            "zh-CN" -> "本地离线提醒"
            "es" -> "Recordatorios locales"
            else -> "Local reminders"
        }
    }

    fun channelDescription(localeCode: String): String {
        return when (normalizeLocale(localeCode)) {
            "zh-CN" -> "设备端静默生成的隐私中性日程提示"
            "es" -> "Avisos locales discretos generados en el dispositivo"
            else -> "Discreet on-device personal reminders"
        }
    }

    /** Fully neutral lock-screen title carrying zero app-name clue (`AND-010`). */
    fun neutralTitle(localeCode: String): String {
        return when (normalizeLocale(localeCode)) {
            "zh-CN" -> "日常提醒"
            "es" -> "Recordatorio diario"
            else -> "Daily reminder"
        }
    }

    fun copyFor(localeCode: String, wireCode: String): Copy {
        val norm = normalizeLocale(localeCode)
        val body = when (norm) {
            "zh-CN" -> when (wireCode) {
                "a" -> "有新的日常计划即将到来"
                "b" -> "今天有一条待确认记录"
                "c" -> "有一条计划待更新状态"
                "d" -> "有一条计划仍待更新"
                "e" -> "记得完成今日简短记录"
                else -> "有一条个人记录等待查看"
            }
            "es" -> when (wireCode) {
                "a" -> "Se acerca un registro programado"
                "b" -> "Tienes una revisión programada hoy"
                "c" -> "Un registro programado espera actualización"
                "d" -> "Una entrada personal sigue pendiente"
                "e" -> "Tómate un momento para tu registro diario"
                else -> "Tienes un aviso personal programado"
            }
            else -> when (wireCode) {
                "a" -> "An upcoming personal note is near"
                "b" -> "You have a scheduled check-in today"
                "c" -> "A scheduled check-in is awaiting update"
                "d" -> "A personal entry is still awaiting update"
                "e" -> "Take a moment for today\u2019s brief entry"
                else -> "You have a scheduled personal reminder"
            }
        }
        return Copy(title = neutralTitle(norm), body = body)
    }
}
