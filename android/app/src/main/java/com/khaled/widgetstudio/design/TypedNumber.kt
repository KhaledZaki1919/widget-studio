package com.khaled.widgetstudio.design

/** A number as people type it, on an Arabic keyboard too: "10", "١٠", "٧٫٥", "1,000". Twin of TypedNumber.swift; both run `typed-numbers.json`. */
object TypedNumber {
    private val thousands = Regex("-?[0-9]{1,3}(,[0-9]{3})+")
    private val number = Regex("-?[0-9]{1,12}(\\.[0-9]{0,6})?")

    /** null when it doesn't read as one number. */
    fun read(text: String): Double? {
        val written = buildString {
            for (character in text.trim()) when {
                character == '٫' -> append('.')
                character == '٬' || character == '\u200E' || character == '\u200F' -> Unit
                character == '−' -> append('-')
                Character.isDigit(character) -> append(Character.getNumericValue(character))
                else -> append(character)
            }
        }
        val plain = (if (thousands.matches(written)) written.replace(",", "") else written).replace(',', '.')
        return if (number.matches(plain)) plain.removeSuffix(".").toDoubleOrNull() else null
    }

    /** The number the way a field shows it, so that reading it back gives the same. */
    fun text(value: Double?): String = value?.toString()?.removeSuffix(".0").orEmpty()
}
