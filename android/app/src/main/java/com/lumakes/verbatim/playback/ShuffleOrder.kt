package com.lumakes.verbatim.playback

import kotlin.random.Random

object ShuffleOrder {
    /**
     * 隨機順序，但指定的那首排第一。
     * ExoPlayer 預設的隨機順序裡，起始曲目可能排在中間，排在它前面的歌就不會被播到；
     * 讓目前這首排第一，接下來的順序才會涵蓋整個佇列。
     */
    fun startingWith(size: Int, first: Int, random: Random = Random.Default): IntArray {
        require(size > 0 && first in 0 until size)
        val rest = (0 until size).filter { it != first }.shuffled(random)
        return (listOf(first) + rest).toIntArray()
    }
}
