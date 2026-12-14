package com.lumakes.verbatim.data

import android.icu.text.Transliterator
import java.text.Collator
import java.util.Locale

/**
 * A–Z 索引的排序與分組，規則同 Mac 版 ArtistIndexing：
 * 中文轉拼音、假名轉羅馬拼音、去掉聲調後取第一個字母；數字、符號或轉不了的歸到 #。
 */
object Indexing {
    val letters = ('A'..'Z').map { it.toString() } + "#"

    private val toLatin by lazy { Transliterator.getInstance("Any-Latin; Latin-ASCII; Lower") }
    private val collator by lazy { Collator.getInstance(Locale.ROOT) }

    fun sortKey(name: String): String = synchronized(toLatin) { toLatin.transliterate(name.trim()) }.trim()

    fun letter(key: String): String {
        val first = key.firstOrNull() ?: return "#"
        return if (first in 'a'..'z') first.uppercaseChar().toString() else "#"
    }

    /** 依字母分組，組內照拼音排序；回傳順序是 A…Z，最後是 #。 */
    fun <T> grouped(items: List<T>, name: (T) -> String): List<Pair<String, List<T>>> {
        val keyed = items.map { it to sortKey(name(it)) }.sortedWith { a, b -> collator.compare(a.second, b.second) }
        val groups = keyed.groupBy({ letter(it.second) }, { it.first })
        return letters.mapNotNull { l -> groups[l]?.let { l to it } }
    }
}
