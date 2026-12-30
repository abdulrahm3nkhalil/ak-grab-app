package com.ak.grab.ui.more.storage

import android.os.Bundle
import android.view.LayoutInflater
import android.view.View
import android.view.ViewGroup
import android.widget.TextView
import androidx.core.view.isVisible
import androidx.fragment.app.Fragment
import androidx.lifecycle.lifecycleScope
import androidx.recyclerview.widget.LinearLayoutManager
import androidx.recyclerview.widget.RecyclerView
import com.ak.grab.R
import com.ak.grab.util.AkMotion
import com.ak.grab.util.AkStorage
import com.google.android.material.dialog.MaterialAlertDialogBuilder
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/**
 * What the app is using on this phone, and the one place it can be cleared from.
 *
 * The row tap opens the file's own details; the delete lives inside that dialog and asks once more,
 * naming the file and its size. A mistap on the list can therefore open a dialog but can never
 * delete anything, which is the rule for a screen whose whole purpose is destructive.
 */
class StorageFragment : Fragment() {

    private lateinit var summary: TextView
    private lateinit var empty: TextView
    private lateinit var list: RecyclerView

    /** The total as it is drawn right now, and the count that is moving it there. */
    private var shownMine = -1L
    private var counting: android.animation.ValueAnimator? = null
    private val adapter = StorageAdapter { entry -> showDetails(entry) }

    override fun onCreateView(
        inflater: LayoutInflater,
        container: ViewGroup?,
        savedInstanceState: Bundle?
    ): View = inflater.inflate(R.layout.fragment_storage, container, false)

    override fun onViewCreated(view: View, savedInstanceState: Bundle?) {
        summary = view.findViewById(R.id.storage_summary)
        empty = view.findViewById(R.id.storage_empty)
        list = view.findViewById(R.id.storage_list)
        list.layoutManager = LinearLayoutManager(requireContext())
        // A deleted row leaves over ROW_OUT and the rows under it move up over ROW_IN, so the list
        // closes the gap instead of the row blinking out of existence and the rest jumping.
        list.itemAnimator = androidx.recyclerview.widget.DefaultItemAnimator().apply {
            removeDuration = AkMotion.ROW_OUT
            addDuration = AkMotion.ROW_IN
            moveDuration = AkMotion.ROW_IN
            changeDuration = AkMotion.ROW_IN
        }
        list.adapter = adapter
        refresh()
    }

    private fun refresh() {
        val context = requireContext().applicationContext
        lifecycleScope.launch {
            val entries = withContext(Dispatchers.IO) { AkStorage.entries(context) }
            val privateBytes = withContext(Dispatchers.IO) { AkStorage.privateBytes(context) }
            val free = withContext(Dispatchers.IO) { AkStorage.freeBytes() }
            val mine = entries.sumOf { it.size } + privateBytes
            adapter.submit(entries)
            countTotalTo(mine, free)
            empty.isVisible = entries.isEmpty()
            list.isVisible = entries.isNotEmpty()
        }
    }

    /**
     * The total is a number that changed, so it moves: from what was on screen to what is there now,
     * in one [AkMotion.SCREEN], in steps rather than a glide. The first value is written without
     * motion - nothing changed, so nothing should move.
     */
    private fun countTotalTo(mine: Long, free: Long) {
        val from = shownMine
        if (from < 0 || from == mine) {
            shownMine = mine
            summary.text = getString(
                R.string.ak_storage_summary,
                AkStorage.format(mine),
                AkStorage.format(free)
            )
            return
        }
        counting?.cancel()
        counting = android.animation.ValueAnimator.ofFloat(from.toFloat(), mine.toFloat()).apply {
            duration = AkMotion.SCREEN
            interpolator = AkMotion.STEP
            addUpdateListener { animator ->
                val at = (animator.animatedValue as Float).toLong()
                summary.text = getString(
                    R.string.ak_storage_summary,
                    AkStorage.format(at),
                    AkStorage.format(free)
                )
            }
            start()
        }
        shownMine = mine
    }

    private fun showDetails(entry: AkStorage.Entry) {
        val where = entry.relative.trimEnd('/').replace("/", " / ")
        MaterialAlertDialogBuilder(requireContext())
            .setTitle(entry.name)
            .setMessage(getString(R.string.ak_storage_details, AkStorage.format(entry.size), where))
            .setNegativeButton(R.string.ak_storage_close) { dialog, _ -> dialog.dismiss() }
            .setPositiveButton(R.string.ak_storage_delete) { _, _ -> confirmDelete(entry) }
            .show()
    }

    private fun confirmDelete(entry: AkStorage.Entry) {
        val context = requireContext().applicationContext
        MaterialAlertDialogBuilder(requireContext())
            .setTitle(R.string.ak_storage_delete_title)
            .setMessage(
                getString(R.string.ak_storage_delete_body, entry.name, AkStorage.format(entry.size))
            )
            .setNegativeButton(R.string.cancel) { dialog, _ -> dialog.dismiss() }
            .setPositiveButton(R.string.ak_storage_delete) { _, _ ->
                lifecycleScope.launch {
                    withContext(Dispatchers.IO) { AkStorage.delete(context, entry) }
                    refresh()
                }
            }
            .show()
    }
}

private class StorageAdapter(
    private val onClick: (AkStorage.Entry) -> Unit
) : RecyclerView.Adapter<StorageAdapter.Holder>() {

    private val items = mutableListOf<AkStorage.Entry>()

    class Holder(view: View) : RecyclerView.ViewHolder(view) {
        val name: TextView = view.findViewById(R.id.storage_name)
        val size: TextView = view.findViewById(R.id.storage_size)
        val where: TextView = view.findViewById(R.id.storage_where)
    }

    fun submit(list: List<AkStorage.Entry>) {
        items.clear()
        items.addAll(list)
        notifyDataSetChanged()
    }

    override fun onCreateViewHolder(parent: ViewGroup, viewType: Int): Holder =
        Holder(LayoutInflater.from(parent.context).inflate(R.layout.item_storage_entry, parent, false))

    override fun getItemCount(): Int = items.size

    override fun onBindViewHolder(holder: Holder, position: Int) {
        val entry = items[position]
        holder.name.text = entry.name
        holder.size.text = AkStorage.format(entry.size)
        holder.where.text = entry.relative.trimEnd('/').replace("/", " / ")
        holder.itemView.setOnClickListener { onClick(entry) }
    }
}
