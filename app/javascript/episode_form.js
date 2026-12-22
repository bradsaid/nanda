// Episode admin form: dynamic add/remove for participants, items, food sources, traps, shelters

function getEpisodeSurvivors() {
  var survivors = [];
  var rows = document.querySelectorAll("#participants-table tbody tr.participant-row");
  rows.forEach(function(row) {
    if (row.style.display === "none") return;
    var select = row.querySelector("select[name*='[survivor_id]']");
    if (select && select.value) {
      var opt = select.options[select.selectedIndex];
      survivors.push({ id: select.value, name: opt.text });
    }
  });
  return survivors;
}

function getEpisodeAppearances() {
  var list = [];
  var rows = document.querySelectorAll("#participants-table tbody tr.participant-row");
  rows.forEach(function(row) {
    if (row.style.display === "none") return;
    var idx = row.getAttribute("data-appearance-idx");
    var select = row.querySelector("select[name*='[survivor_id]']");
    if (idx && select && select.value) {
      var opt = select.options[select.selectedIndex];
      list.push({ idx: idx, id: select.value, name: opt.text });
    }
  });
  return list;
}

function updateBulkGivenRecipients() {
  var container = document.getElementById("bulk-given-recipients");
  if (!container) return;
  var prevChecked = {};
  container.querySelectorAll(".bulk-given-recipient:checked").forEach(function(cb) {
    prevChecked[cb.value] = true;
  });
  var appearances = getEpisodeAppearances();
  if (appearances.length === 0) {
    container.innerHTML = '<span class="text-muted small">No participants yet</span>';
    return;
  }
  var html = '';
  html += '<div class="form-check form-check-inline me-2">';
  html += '<input type="checkbox" class="form-check-input" id="bulk-given-all">';
  html += '<label class="form-check-label small fw-bold" for="bulk-given-all">All</label>';
  html += '</div>';
  appearances.forEach(function(a) {
    var cbId = 'bulk_given_app_' + a.idx;
    var span = document.createElement('span');
    span.textContent = a.name;
    var checkedAttr = prevChecked[a.idx] ? ' checked' : '';
    html += '<div class="form-check form-check-inline">';
    html += '<input type="checkbox" class="form-check-input bulk-given-recipient" value="' + a.idx + '" id="' + cbId + '"' + checkedAttr + '>';
    html += '<label class="form-check-label small" for="' + cbId + '">' + span.innerHTML + '</label>';
    html += '</div>';
  });
  container.innerHTML = html;
}

// The "Given to" (Team / Each person) select only applies to given items: show and
// enable it for a given row, hide and disable it (so it is not submitted) otherwise.
// Teams in a participant arrangement, same rule as Episode.team_count_for: the parts of
// "3+3+3+3" that are positive whole numbers; one team when there are none ("Standard").
// Returns the note shown next to the Team control, or "" when there is only one team.
function teamCountNote() {
  var field = document.getElementById("episode_participant_arrangement");
  if (!field) return "";
  var teams = field.value.split("+").filter(function(part) {
    part = part.trim();
    return /^[0-9]+$/.test(part) && !/^0+$/.test(part);
  }).length;
  return teams > 1 ? teams + " teams" : "";
}

function refreshTeamCountNotes() {
  var note = teamCountNote();
  document.querySelectorAll(".team-count-note").forEach(function(el) {
    el.textContent = note;
  });
}

function syncGivenScope(entry) {
  var src   = entry.querySelector("select.item-source");
  var scope = entry.querySelector("select.item-given-scope");
  if (!src || !scope) return;
  var isGiven = src.value === "given";
  scope.style.display = isGiven ? "" : "none";
  scope.disabled = !isGiven;
  var note = entry.querySelector(".item-given-scope-note");
  if (note) { note.style.display = isGiven ? "" : "none"; note.textContent = teamCountNote(); }
}

function populateBuilderCheckboxes(container, survivors, namePrefix, idPrefix, fieldName) {
  fieldName = fieldName || 'builder_ids';
  var html = '';
  survivors.forEach(function(s) {
    var cbId = idPrefix + '_' + fieldName.replace('_ids', '') + '_' + s.id;
    var escaped = document.createElement('span');
    escaped.textContent = s.name;
    html += '<div class="form-check form-check-inline">';
    html += '<input type="checkbox" class="form-check-input" name="' + namePrefix + '[' + fieldName + '][]" value="' + s.id + '" id="' + cbId + '">';
    html += '<label class="form-check-label" for="' + cbId + '">' + escaped.innerHTML + '</label>';
    html += '</div>';
  });
  container.innerHTML = html;
}

// WeakSet (not a data-* flag): Turbo page-cache snapshots would keep a data flag
// and skip re-binding after restore. Document-level listeners are registered once.
var initialisedForms = new WeakSet();
var documentListenersBound = false;

// Item rows use Bootstrap .d-flex (display:flex !important). A plain inline
// display:none loses to that, so the X click marks _destroy but the row stays
// on screen. !important on the inline style wins over the utility class.
function hideFormRow(el) {
  if (el) el.style.setProperty("display", "none", "important");
}

function bindDocumentListeners() {
  if (documentListenersBound) return;
  documentListenersBound = true;

  // Toggle all recipients / given-scope / arrangement / survivor changes
  document.addEventListener("change", function(e) {
    if (e.target.id === "bulk-given-all") {
      var checked = e.target.checked;
      document.querySelectorAll(".bulk-given-recipient").forEach(function(cb) { cb.checked = checked; });
    }
    // The number of teams follows the Participant arrangement
    if (e.target.id === "episode_participant_arrangement") refreshTeamCountNotes();
    // Show the Team / Each person choice only for "given" items
    if (e.target.classList && e.target.classList.contains("item-source")) {
      var itemEntry = e.target.closest(".item-entry");
      if (itemEntry) syncGivenScope(itemEntry);
    }
    // Refresh recipient list when a participant's survivor changes
    if (e.target.matches("select[name*='[survivor_id]']")) {
      updateBulkGivenRecipients();
    }
    // Toggle trap dropdown on food source method change
    if (e.target.classList && e.target.classList.contains("food-source-method")) {
      var row = e.target.closest("tr.food-source-row");
      if (!row) return;
      var trapSelect = row.querySelector(".trap-select");
      if (trapSelect) {
        trapSelect.style.display = (e.target.value === "trapped") ? "" : "none";
        if (e.target.value !== "trapped") trapSelect.value = "";
      }
    }
  });

  // Add/remove item, participant, and generic rows (delegation survives Turbo body swaps)
  document.addEventListener("click", function(e) {
    // Add item to a participant
    var addItemBtn = e.target.closest(".add-item-btn");
    if (addItemBtn) {
      var appIdx = addItemBtn.getAttribute("data-appearance-idx");
      var container = addItemBtn.parentElement.querySelector(".items-container");
      if (!container) return;
      var tmpl = document.getElementById("item-template");
      var itemIdx = Date.now();
      var html = tmpl.innerHTML.replace(/APP_IDX/g, appIdx).replace(/ITEM_IDX/g, itemIdx);
      container.insertAdjacentHTML("beforeend", html);
      return;
    }

    // Remove item
    var removeItemBtn = e.target.closest(".remove-item-btn");
    if (removeItemBtn) {
      var entry = removeItemBtn.closest(".item-entry");
      if (!entry) return;
      var destroyField = entry.querySelector("input[name*='_destroy']");
      var idField = entry.querySelector("input[name*='[id]']");
      if (destroyField && idField) {
        destroyField.value = "1";
        hideFormRow(entry);
      } else {
        entry.remove();
      }
      return;
    }

    // Remove participant
    var removePartBtn = e.target.closest(".remove-participant-btn");
    if (removePartBtn) {
      var row = removePartBtn.closest("tr.participant-row");
      if (!row) return;
      var itemsRow = row.nextElementSibling;
      var destroyField = row.querySelector("input[name*='_destroy']");
      if (destroyField && row.querySelector("input[name*='[id]']")) {
        destroyField.value = "1";
        hideFormRow(row);
        if (itemsRow && itemsRow.classList.contains("items-row")) hideFormRow(itemsRow);
      } else {
        if (itemsRow && itemsRow.classList.contains("items-row")) itemsRow.remove();
        row.remove();
      }
      updateBulkGivenRecipients();
      return;
    }

    // Remove food source, trap, or shelter row
    var removeRowBtn = e.target.closest(".remove-row-btn");
    if (removeRowBtn) {
      var row = removeRowBtn.closest("tr");
      var destroyField = row.querySelector("input[name*='_destroy']");
      if (destroyField && row.querySelector("input[name*='[id]']")) {
        destroyField.value = "1";
        hideFormRow(row);
      } else {
        row.remove();
      }
      return;
    }
  });
}

function initEpisodeForm() {
  var form = document.querySelector("#participants-table");
  if (!form) return;
  if (initialisedForms.has(form)) return;
  initialisedForms.add(form);

  // ===== No-Traps toggle =====
  var noTrapsCb   = document.getElementById("episode_no_traps");
  var trapsBody   = document.getElementById("traps-section-body");
  function syncTrapsVisibility() {
    if (!noTrapsCb || !trapsBody) return;
    trapsBody.style.display = noTrapsCb.checked ? "none" : "";
  }
  syncTrapsVisibility();
  noTrapsCb?.addEventListener("change", syncTrapsVisibility);

  // ===== Add Participant =====
  document.getElementById("add-participant")?.addEventListener("click", function() {
    var tbody = document.querySelector("#participants-table tbody");
    var tmpl  = document.getElementById("participant-template");
    var idx   = Date.now();
    var html  = tmpl.innerHTML.replace(/NEW_IDX/g, idx);
    tbody.insertAdjacentHTML("beforeend", html);
    updateBulkGivenRecipients();
  });

  // ===== Copy participants from previous episode in this season =====
  var seasonSelect = document.getElementById("episode_season_id_select");
  var copyControls = document.getElementById("copy-participants-controls");
  var copyBtn      = document.getElementById("copy-prev-participants");

  function hideCopyControls() {
    if (copyControls) copyControls.style.display = "none";
  }
  hideCopyControls();

  // Fetch season metadata, then (a) reveal the copy-participants button only
  // for continuous-story seasons and (b) auto-fill empty metadata fields from
  // the latest episode in that season. When editing an existing episode we
  // pass &exclude_episode_id= so "previous" doesn't return the episode we're
  // currently looking at.
  function currentEpisodeIdFromUrl() {
    var m = window.location.pathname.match(/\/admin\/episodes\/([^\/]+)\/edit/);
    return m ? m[1] : null;
  }
  function buildLatestPrevUrl() {
    var url = "/admin/seasons/" + seasonSelect.value + "/latest_episode_participants.json";
    var epId = currentEpisodeIdFromUrl();
    if (epId) url += "?exclude_episode_id=" + encodeURIComponent(epId);
    return url;
  }

  async function handleSeasonChange() {
    if (!seasonSelect || !seasonSelect.value) {
      hideCopyControls();
      return;
    }
    try {
      var res = await fetch(buildLatestPrevUrl(), {
        headers: { "Accept": "application/json" }
      });
      if (!res.ok) { hideCopyControls(); return; }
      var data = await res.json();
      if (!data) { hideCopyControls(); return; }

      if (copyControls) {
        copyControls.style.display = data.continuous_story ? "" : "none";
      }
      if (!data.continuous_story) return;

      function setIfEmpty(elId, value) {
        if (value == null) return;
        var el = document.getElementById(elId);
        if (!el) return;
        var current = (el.value || "").trim();
        if (current === "") {
          el.value = String(value);
        }
      }

      setIfEmpty("episode_location_id",             data.location_id);
      setIfEmpty("episode_scheduled_days",          data.scheduled_days);
      setIfEmpty("episode_participant_arrangement", data.participant_arrangement);
      setIfEmpty("episode_type_modifiers",          data.type_modifiers);
      refreshTeamCountNotes();
    } catch (e) {
      console.warn("[season change]", e);
      hideCopyControls();
    }
  }

  handleSeasonChange();
  seasonSelect?.addEventListener("change", handleSeasonChange);

  copyBtn?.addEventListener("click", async function() {
    if (!seasonSelect || !seasonSelect.value) return;
    copyBtn.disabled = true;
    var original_label = copyBtn.textContent;
    copyBtn.textContent = "Loading…";
    try {
      var res = await fetch(buildLatestPrevUrl(), {
        headers: { "Accept": "application/json" }
      });
      if (!res.ok) throw new Error("HTTP " + res.status);
      var data = await res.json();
      var participants = data.participants || [];
      if (participants.length === 0 && !(data.exited || []).length) {
        alert(data.note || "No previous episode in this season.");
        return;
      }

      var tbody = document.querySelector("#participants-table tbody");
      var tmpl  = document.getElementById("participant-template");

      // Bulk-imported seasons list the whole cast on every episode, so the
      // form may already carry people who tapped out earlier. Take them off
      // (they're confirmed on save), but leave anyone who has items recorded
      // here, since that row is clearly more than an import artifact.
      var exitedById = {};
      (data.exited || []).forEach(function(x) { exitedById[String(x.survivor_id)] = x; });
      var removed = [], kept = [];
      tbody.querySelectorAll("tr.participant-row").forEach(function(row) {
        if (row.style.display === "none") return;
        var sel = row.querySelector("select[name*='[survivor_id]']");
        var exit = sel && exitedById[String(sel.value)];
        if (!exit) return;
        var itemsRow = row.nextElementSibling;
        var liveItems = itemsRow && itemsRow.classList.contains("items-row")
          ? Array.prototype.filter.call(itemsRow.querySelectorAll(".item-entry"), function(e) { return e.style.display !== "none"; }).length
          : 0;
        if (liveItems > 0) { kept.push(exit.full_name); return; }
        var destroyField = row.querySelector("input[name*='_destroy']");
        if (destroyField && row.querySelector("input[name*='[id]']")) {
          destroyField.value = "1";
          hideFormRow(row);
          if (itemsRow && itemsRow.classList.contains("items-row")) hideFormRow(itemsRow);
        } else {
          if (itemsRow && itemsRow.classList.contains("items-row")) itemsRow.remove();
          row.remove();
        }
        removed.push(exit.full_name + " (E" + exit.number_in_season + ")");
      });

      // Skip anyone already on this episode. Appending them again produced a
      // duplicate (survivor, episode) row, which the database refuses on save.
      var alreadyHere = {};
      tbody.querySelectorAll("tr.participant-row").forEach(function(row) {
        if (row.style.display === "none") return;
        var sel = row.querySelector("select[name*='[survivor_id]']");
        if (sel && sel.value) alreadyHere[String(sel.value)] = true;
      });
      var skipped = participants.filter(function(p) { return alreadyHere[String(p.survivor_id)]; }).length;
      participants = participants.filter(function(p) { return !alreadyHere[String(p.survivor_id)]; });
      if (participants.length === 0 && removed.length === 0) {
        var msg = "Everyone from the previous episode is already on this one" + (skipped ? " (" + skipped + " skipped)." : ".");
        if (kept.length) msg += "\nNot removed because they have items on this episode: " + kept.join(", ");
        alert(msg);
        return;
      }

      participants.forEach(function(p, i) {
        var idx  = Date.now() + i;
        var html = tmpl.innerHTML.replace(/NEW_IDX/g, idx);
        tbody.insertAdjacentHTML("beforeend", html);
        var newRow = tbody.lastElementChild.previousElementSibling || tbody.lastElementChild;
        // The template renders TWO rows (participant + items-row). Walk back to the participant-row.
        var participantRow = tbody.querySelector("tr.participant-row[data-appearance-idx='" + idx + "']");
        if (!participantRow) return;
        var survivorSelect = participantRow.querySelector("select[name*='[survivor_id]']");
        if (survivorSelect) survivorSelect.value = String(p.survivor_id);
        var roleSelect = participantRow.querySelector("select[name*='[role]']");
        if (roleSelect && p.role) roleSelect.value = String(p.role);
        var startInput = participantRow.querySelector("input[name*='[starting_psr]']");
        if (startInput && p.starting_psr != null) startInput.value = String(p.starting_psr);
      });

      updateBulkGivenRecipients();
      var note = data.from_episode ? ("Copied " + participants.length + " from \"" + data.from_episode.title + "\"") : ("Copied " + participants.length);
      if (skipped) note += " (" + skipped + " already here)";
      if (removed.length) note += "; removed " + removed.length + " who exited earlier";
      note += ".";
      copyBtn.textContent = "✓ " + note;
      if (removed.length || kept.length) {
        var detail = "";
        if (removed.length) detail += "Removed (save to confirm): " + removed.join(", ");
        if (kept.length) detail += (detail ? "\n" : "") + "Kept because they have items here: " + kept.join(", ");
        alert(detail);
      }
      setTimeout(function() { copyBtn.textContent = original_label; copyBtn.disabled = false; }, 3500);
    } catch (e) {
      console.error("[copy-participants]", e);
      alert("Could not load previous participants.");
      copyBtn.textContent = original_label;
      copyBtn.disabled = false;
    }
  });

  // ===== Quick Add Given Item — fan one item out to multiple survivors =====
  updateBulkGivenRecipients();
  refreshTeamCountNotes();

  document.getElementById("bulk-given-add")?.addEventListener("click", function() {
    var itemSelect = document.getElementById("bulk-given-item");
    var qtyInput   = document.getElementById("bulk-given-qty");
    if (!itemSelect || !itemSelect.value) {
      alert("Pick an item first.");
      return;
    }
    var qty = parseInt(qtyInput.value, 10) || 1;
    var itemId = itemSelect.value;
    var scopeRadio = document.querySelector("input[name='bulk_given_scope']:checked");
    var givenScope = scopeRadio ? scopeRadio.value : "team";
    var checked = document.querySelectorAll(".bulk-given-recipient:checked");
    if (checked.length === 0) {
      alert("Pick at least one survivor.");
      return;
    }
    var tmpl = document.getElementById("item-template");
    var skipped = 0;
    checked.forEach(function(cb, i) {
      var appIdx = cb.value;
      var container = document.querySelector(".items-container[data-appearance-idx='" + appIdx + "']");
      if (!container) return;

      // Skip if this survivor already has the same (item, source) — the DB
      // has a unique index on (appearance_id, item_id, source).
      var existing = container.querySelectorAll(".item-entry");
      var alreadyHas = false;
      existing.forEach(function(entry) {
        if (entry.style.display === "none") return;
        var destroyFld = entry.querySelector("input[name*='_destroy']");
        if (destroyFld && destroyFld.value === "1") return;
        var existItem = entry.querySelector("select[name*='[item_id]']");
        var existSrc  = entry.querySelector("select[name*='[source]']");
        if (existItem && existSrc && existItem.value === String(itemId) && existSrc.value === "given") {
          alreadyHas = true;
        }
      });
      if (alreadyHas) { skipped++; return; }

      var itemIdx = Date.now() + i;
      var html = tmpl.innerHTML.replace(/APP_IDX/g, appIdx).replace(/ITEM_IDX/g, itemIdx);
      container.insertAdjacentHTML("beforeend", html);
      var entry  = container.lastElementChild;
      var itemFld = entry.querySelector("select[name*='[item_id]']");
      var srcFld  = entry.querySelector("select[name*='[source]']");
      var qtyFld  = entry.querySelector("input[name*='[quantity]']");
      if (itemFld) itemFld.value = itemId;
      if (srcFld)  srcFld.value  = "given";
      if (qtyFld)  qtyFld.value  = qty;
      var scopeFld = entry.querySelector("select.item-given-scope");
      if (scopeFld) scopeFld.value = givenScope;
      syncGivenScope(entry);
    });
    itemSelect.value = "";
  });

  // ===== Add Food Source =====
  document.getElementById("add-food-source")?.addEventListener("click", function() {
    var tbody = document.querySelector("#food-sources-table tbody");
    var tmpl  = document.getElementById("food-source-template");
    var idx   = Date.now();
    var html  = tmpl.innerHTML.replace(/FS_IDX/g, idx);
    tbody.insertAdjacentHTML("beforeend", html);
    var newRow = tbody.querySelector("tr.food-source-row:last-child");
    var container = newRow.querySelector(".survivor-checkboxes");
    if (container) {
      populateBuilderCheckboxes(
        container,
        getEpisodeSurvivors(),
        "episode[food_sources_attributes][" + idx + "]",
        "fs_" + idx,
        "survivor_ids"
      );
    }
  });

  // ===== Add Trap =====
  document.getElementById("add-trap")?.addEventListener("click", function() {
    var tbody = document.querySelector("#traps-table tbody");
    var tmpl  = document.getElementById("trap-template");
    var idx   = Date.now();
    var html  = tmpl.innerHTML.replace(/TRAP_IDX/g, idx);
    tbody.insertAdjacentHTML("beforeend", html);
    var newRow = tbody.querySelector("tr.trap-row:last-child");
    var container = newRow.querySelector(".builder-checkboxes");
    if (container) {
      populateBuilderCheckboxes(
        container,
        getEpisodeSurvivors(),
        "episode[episode_traps_attributes][" + idx + "]",
        "trap_" + idx
      );
    }
  });

  // ===== Add Shelter =====
  document.getElementById("add-shelter")?.addEventListener("click", function() {
    var tbody = document.querySelector("#shelters-table tbody");
    var tmpl  = document.getElementById("shelter-template");
    var idx   = Date.now();
    var html  = tmpl.innerHTML.replace(/SH_IDX/g, idx);
    tbody.insertAdjacentHTML("beforeend", html);
    var newRow = tbody.querySelector("tr.shelter-row:last-child");
    var container = newRow.querySelector(".builder-checkboxes");
    if (container) {
      populateBuilderCheckboxes(
        container,
        getEpisodeSurvivors(),
        "episode[episode_shelters_attributes][" + idx + "]",
        "shelter_" + idx
      );
    }
  });

  // ===== Add Medical Call =====
  document.getElementById("add-medical-call")?.addEventListener("click", function() {
    var tbody = document.querySelector("#medical-calls-table tbody");
    var tmpl  = document.getElementById("medical-call-template");
    var idx   = Date.now();
    var html  = tmpl.innerHTML.replace(/MC_IDX/g, idx);
    tbody.insertAdjacentHTML("beforeend", html);
    // Populate the survivor dropdown with the current participants
    var newRow = tbody.querySelector("tr.medical-call-row:last-child");
    var select = newRow.querySelector("select[name*='[survivor_id]']");
    if (select) {
      // Reset to just the placeholder, then add current survivors
      while (select.options.length > 1) select.remove(1);
      getEpisodeSurvivors().forEach(function(s) {
        var opt = document.createElement("option");
        opt.value = s.id;
        opt.textContent = s.name;
        select.appendChild(opt);
      });
    }
  });

  // ===== Add Bushcraft Item =====
  document.getElementById("add-bushcraft-item")?.addEventListener("click", function() {
    var tbody = document.querySelector("#bushcraft-items-table tbody");
    var tmpl  = document.getElementById("bushcraft-item-template");
    var idx   = Date.now();
    var html  = tmpl.innerHTML.replace(/BI_IDX/g, idx);
    tbody.insertAdjacentHTML("beforeend", html);
    var newRow = tbody.querySelector("tr.bushcraft-item-row:last-child");
    var container = newRow.querySelector(".builder-checkboxes");
    if (container) {
      populateBuilderCheckboxes(
        container,
        getEpisodeSurvivors(),
        "episode[bushcraft_items_attributes][" + idx + "]",
        "bushcraft_" + idx
      );
    }
  });
}

bindDocumentListeners();
document.addEventListener("turbo:load", initEpisodeForm);
document.addEventListener("DOMContentLoaded", initEpisodeForm);
// Loaded lazily from app.js (possibly after turbo:load has already fired).
// initEpisodeForm is idempotent, so also run it now if the DOM is ready.
if (document.readyState !== "loading") initEpisodeForm();
