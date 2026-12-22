#==============================================================================
# ** Map Enemy System
#------------------------------------------------------------------------------
#  Turns events into visible enemies: they notice the player, chase or shoot,
#  start a battle on contact and drop items when they are defeated.
#
#  Installation:
#    Insert a new script entry above Main and paste this script into it.
#
#  Creating an enemy:
#    Create an event, choose any character graphic and a movement type (for
#    example Random) and add a comment to the event page:
#
#      <enemy>
#      troop: 1
#      sight: 5; chase: 8
#      drop: item 1, 50%
#
#    The comment window of RPG Maker XP holds 6 lines. For more settings, write
#    several in one line, separated by semicolons, or add another comment that
#    also starts with <enemy>. A closing </enemy> is possible but not needed.
#    The settings are also read from a Script command.
#
#  Settings (only troop is required):
#    troop: 1            Troop ID; several IDs (1, 2, 5) are chosen at random
#    sight: 5            Distance in tiles at which the player is noticed
#    view: around        Notices the player on all sides (default: front)
#    chase: 8            Distance the enemy follows the player (0: stays)
#    speed: 4            Movement speed while chasing (1-6)
#    shoot: 4, Fireball  Shooting distance and projectile; a third value
#                        sets the seconds between shots (4, Fireball, 1.5)
#    drop: item 1, 50%   Dropped item with its chance; can be used repeatedly
#                        (item 1 x2, 50% / weapon 3, 10% / armor 2 / gold 80)
#    respawn: map        map: when the map is entered again (default)
#                        never: stays defeated / 60: after 60 seconds
#    switch: A           Self switch (A-D) or switch ID turned on by a victory
#    escape: no          The battle cannot be escaped
#    lose: yes           The game continues after a defeat
#
#  First turn:
#    Reaching an enemy from behind gives the party the first turn. Being hit
#    by a projectile or caught from behind gives it to the enemies.
#==============================================================================

module MapEnemies
  #--------------------------------------------------------------------------
  # * Configuration: Defaults for Settings that are Not in the Comment
  #--------------------------------------------------------------------------
  DEFAULT_SIGHT = 5                   # Tiles
  DEFAULT_CHASE = 8                   # Tiles
  DEFAULT_SHOT_INTERVAL = 2.0         # Seconds between shots
  #--------------------------------------------------------------------------
  # * Configuration: Projectiles
  #     name => [color or character file, pixels per frame, sound effect]
  #     A character file name can also be used directly in the comment.
  #--------------------------------------------------------------------------
  PROJECTILES = {
    "Fireball" => [Color.new(255, 96, 0),    5, "117-Fire01"],
    "Ice"      => [Color.new(64, 176, 255),  5, "120-Ice01"],
    "Poison"   => [Color.new(96, 200, 32),   4, "126-Water01"],
    "Shadow"   => [Color.new(128, 48, 192),  4, "138-Darkness01"],
    "Stone"    => [Color.new(128, 112, 96),  6, "062-Swing01"]
  }
  #--------------------------------------------------------------------------
  # * Configuration: Behavior (40 frames = 1 second)
  #--------------------------------------------------------------------------
  NOTICE_FRAMES = 24                  # Pause after noticing the player
  LOSE_FRAMES = 80                    # Time until a hidden player is lost
  STUN_FRAMES = 120                   # Stun after an escaped battle
  SAFE_FRAMES = 40                    # Protection from the next battle
  RESPAWN_DISTANCE = 8                # Timed respawn only this far away
  SEE_OVER_TAGS = []                  # Terrain tags of impassable tiles that
                                      # do not block sight, such as water
  #--------------------------------------------------------------------------
  # * Configuration: Texts and Sounds ("" for no sound)
  #--------------------------------------------------------------------------
  TEXT_PLAYER_FIRST = "First strike!"
  TEXT_ENEMY_FIRST = "Surprise attack!"
  NOTICE_SE = "015-Jump01"
  PICKUP_SE = "056-Right02"
  GOLD_ICON = "032-Item01"

  @map = nil
  @brains = {}
  @projectiles = []
  @labels = []
  @bitmaps = {}
  @safe_time = 0
  @battle_proc = nil
  @advantage = nil
  #--------------------------------------------------------------------------
  # * Public Module Variables
  #--------------------------------------------------------------------------
  class << self
    attr_reader   :projectiles        # projectiles on the current map
    attr_reader   :labels             # texts of collected items
    attr_accessor :advantage          # side with the first turn
  end
  #--------------------------------------------------------------------------
  # * Reset (new map or loaded game)
  #--------------------------------------------------------------------------
  def self.reset
    @map = $game_map
    @brains = {}
    @projectiles = []
    @labels = []
  end
  #--------------------------------------------------------------------------
  # * Get Enemy Behavior of an Event (nil if the event is not an enemy)
  #     Kept outside the event so that save files stay independent of it.
  #--------------------------------------------------------------------------
  def self.brain(event)
    reset unless @map.equal?($game_map)
    page = event.map_enemy_page
    entry = @brains[event]
    if entry == nil or not entry[0].equal?(page)
      settings = page == nil ? nil : Settings.read(event, page.list)
      brain = settings == nil ? nil : Brain.new(event, settings)
      entry = @brains[event] = [page, brain]
    end
    return entry[1]
  end
  #--------------------------------------------------------------------------
  # * Get All Enemies with a Balloon
  #--------------------------------------------------------------------------
  def self.balloons
    list = []
    for entry in @brains.values
      list.push(entry[1]) if entry[1] != nil and entry[1].balloon != nil
    end
    return list
  end
  #--------------------------------------------------------------------------
  # * Determine if Enemies are Paused
  #--------------------------------------------------------------------------
  def self.paused?
    return ($game_temp.battle_calling or $game_temp.player_transferring or
            $game_temp.message_window_showing or
            $game_system.map_interpreter.running?)
  end
  #--------------------------------------------------------------------------
  # * Determine if a Battle Can Start
  #--------------------------------------------------------------------------
  def self.battle_ready?
    return (not paused? and @safe_time == 0 and not $game_player.jumping?)
  end
  #--------------------------------------------------------------------------
  # * Frame Update
  #--------------------------------------------------------------------------
  def self.update
    reset unless @map.equal?($game_map)
    for label in @labels
      label[1] -= 1
    end
    @labels.delete_if {|label| label[1] <= 0 }
    return if paused?
    @safe_time -= 1 if @safe_time > 0
    for projectile in @projectiles
      projectile.update
    end
    @projectiles.delete_if {|projectile| projectile.finished? }
    update_drops
    update_respawn if Graphics.frame_count % 40 == 0
  end
  #--------------------------------------------------------------------------
  # * Start Battle
  #     advantage : side with the first turn (:player, :enemy or nil)
  #--------------------------------------------------------------------------
  def self.start_battle(brain, advantage)
    settings = brain.settings
    @pending_advantage = advantage
    @battle_proc = Proc.new {|result| finish_battle(brain, result) }
    $game_temp.battle_calling = true
    $game_temp.battle_troop_id = settings.troops[rand(settings.troops.size)]
    $game_temp.battle_can_escape = settings.escape
    $game_temp.battle_can_lose = settings.lose
    $game_temp.battle_proc = @battle_proc
  end
  #--------------------------------------------------------------------------
  # * Prepare Called Battle (random encounters have no advantage)
  #--------------------------------------------------------------------------
  def self.prepare_battle
    own = (@battle_proc != nil and
           @battle_proc.equal?($game_temp.battle_proc))
    @advantage = own ? @pending_advantage : nil
    @projectiles.clear
  end
  #--------------------------------------------------------------------------
  # * Finish Battle
  #     result : results (0:win 1:escape 2:lose)
  #--------------------------------------------------------------------------
  def self.finish_battle(brain, result)
    @battle_proc = nil
    @safe_time = SAFE_FRAMES
    if result == 0
      defeat(brain)
    else
      brain.stun
    end
  end
  #--------------------------------------------------------------------------
  # * Defeat Enemy
  #--------------------------------------------------------------------------
  def self.defeat(brain)
    event = brain.event
    settings = brain.settings
    leave_drops(event, settings.drops.find_all {|drop| rand(100) < drop[3] })
    case settings.switch
    when String
      $game_self_switches[[$game_map.map_id, event.id, settings.switch]] = true
    when Integer
      $game_switches[settings.switch] = true
    end
    $game_map.refresh
    # The switch may have activated a page that is not an enemy
    return unless brain(event).equal?(brain)
    time = settings.respawn
    time = Graphics.frame_count + time * 40 if time > 0
    $game_system.map_enemies[[$game_map.map_id, event.id]] = time
    event.erase
  end
  #--------------------------------------------------------------------------
  # * Prepare Enemies of a New Map
  #--------------------------------------------------------------------------
  def self.setup_map
    defeated = $game_system.map_enemies
    for event in $game_map.events.values
      key = [$game_map.map_id, event.id]
      time = defeated[key]
      next if time == nil or brain(event) == nil
      if time == 0 or (time > 0 and Graphics.frame_count >= time)
        defeated.delete(key)
      else
        event.erase
      end
    end
  end
  #--------------------------------------------------------------------------
  # * Update Timed Respawn
  #--------------------------------------------------------------------------
  def self.update_respawn
    for key, time in $game_system.map_enemies.to_a
      next if key[0] != $game_map.map_id or time <= 0
      next if Graphics.frame_count < time
      event = $game_map.events[key[1]]
      if event == nil
        $game_system.map_enemies.delete(key)
      elsif event.map_enemy_respawn
        $game_system.map_enemies.delete(key)
      end
    end
  end
  #--------------------------------------------------------------------------
  # * Leave Drops on the Map
  #     Each drop is saved as [map ID, x, y, kind, ID, amount].
  #--------------------------------------------------------------------------
  def self.leave_drops(event, drops)
    tiles = []
    for offset in [[0, 0], [0, 1], [-1, 0], [1, 0], [0, -1]]
      x = event.x + offset[0]
      y = event.y + offset[1]
      next unless $game_map.passable?(x, y, 0)
      next if x == $game_player.x and y == $game_player.y
      # Drops must not end up behind a wall or a cliff
      direction = {[0, 1] => 2, [-1, 0] => 4, [1, 0] => 6, [0, -1] => 8}[offset]
      next if direction != nil and not walkable?(event.x, event.y, direction)
      tiles.push([x, y])
    end
    # Enemies above water or walls leave their drops at the player
    unless $game_map.passable?(event.x, event.y, 0)
      tiles = [[$game_player.x, $game_player.y]]
    end
    tiles = [[event.x, event.y]] if tiles.empty?
    drops.each_with_index do |drop, i|
      x, y = tiles[i % tiles.size]
      $game_system.map_drops.push([$game_map.map_id, x, y] + drop[0, 3])
    end
  end
  #--------------------------------------------------------------------------
  # * Get Drops on the Current Map
  #--------------------------------------------------------------------------
  def self.drops
    return $game_system.map_drops.find_all {|d| d[0] == $game_map.map_id }
  end
  #--------------------------------------------------------------------------
  # * Collect Drops
  #--------------------------------------------------------------------------
  def self.update_drops
    return if $game_system.map_drops.empty?
    return if $game_player.moving? or $game_player.jumping?
    for drop in drops
      next if drop[1] != $game_player.x or drop[2] != $game_player.y
      $game_system.map_drops.delete_if {|d| d.equal?(drop) }
      collect(drop[3], drop[4], drop[5])
    end
  end
  #--------------------------------------------------------------------------
  # * Collect One Drop
  #--------------------------------------------------------------------------
  def self.collect(kind, id, amount)
    # Use the Item Popup System if it is installed
    if $item_popup_manager != nil
      case kind
      when "item"
        $game_party.item_popup(id, amount)
      when "weapon"
        $game_party.weapon_popup(id, amount)
      when "armor"
        $game_party.armor_popup(id, amount)
      when "gold"
        $game_party.gold_popup(amount)
      end
      return
    end
    case kind
    when "item"
      $game_party.gain_item(id, amount)
    when "weapon"
      $game_party.gain_weapon(id, amount)
    when "armor"
      $game_party.gain_armor(id, amount)
    when "gold"
      $game_party.gain_gold(amount)
    end
    play_se(PICKUP_SE)
    if kind == "gold"
      text = amount.to_s + " " + $data_system.words.gold
    else
      text = data(kind, id).name
      text += " x" + amount.to_s if amount > 1
    end
    @labels.push([text, 70])
  end
  #--------------------------------------------------------------------------
  # * Get Item, Weapon or Armor
  #--------------------------------------------------------------------------
  def self.data(kind, id)
    case kind
    when "item"
      return $data_items[id]
    when "weapon"
      return $data_weapons[id]
    when "armor"
      return $data_armors[id]
    end
    return nil
  end
  #--------------------------------------------------------------------------
  # * Play Sound Effect
  #--------------------------------------------------------------------------
  def self.play_se(name)
    $game_system.se_play(RPG::AudioFile.new(name, 80, 100)) if name != ""
  end
  #--------------------------------------------------------------------------
  # * Determine if a Tile Blocks Sight and Projectiles
  #--------------------------------------------------------------------------
  def self.blocked?(x, y)
    return true unless $game_map.valid?(x, y)
    return false if $game_map.passable?(x, y, 0)
    return (not SEE_OVER_TAGS.include?($game_map.terrain_tag(x, y)))
  end
  #--------------------------------------------------------------------------
  # * Determine if the Line Between Two Tiles is Clear
  #--------------------------------------------------------------------------
  def self.clear_line?(x1, y1, x2, y2)
    steps = [(x2 - x1).abs, (y2 - y1).abs].max
    for i in 1...steps
      x = (x1 + (x2 - x1) * i * 1.0 / steps).round
      y = (y1 + (y2 - y1) * i * 1.0 / steps).round
      return false if blocked?(x, y)
    end
    return true
  end
  #--------------------------------------------------------------------------
  # * Determine if the Tiles Allow a Step (without events)
  #--------------------------------------------------------------------------
  def self.walkable?(x, y, d)
    new_x = x + (d == 6 ? 1 : d == 4 ? -1 : 0)
    new_y = y + (d == 2 ? 1 : d == 8 ? -1 : 0)
    return false unless $game_map.valid?(new_x, new_y)
    return (open_tile?(x, y, d) and open_tile?(new_x, new_y, 10 - d))
  end
  def self.open_tile?(x, y, d)
    bit = (1 << (d / 2 - 1)) & 0x0f
    for i in [2, 1, 0]
      tile_id = $game_map.data[x, y, i]
      return false if tile_id == nil
      passage = $game_map.passages[tile_id]
      return false if passage & bit != 0 or passage & 0x0f == 0x0f
      return true if $game_map.priorities[tile_id] == 0
    end
    return true
  end
  #--------------------------------------------------------------------------
  # * Find Path (A* search)
  #     Returns a list of directions, nil if there is no path, or false if
  #     another enemy has already searched in this frame.
  #--------------------------------------------------------------------------
  SEARCH_LIMIT = 250                  # Maximum number of examined tiles
  SEARCH_WAIT = 20                    # Frames until a failed search is repeated
  def self.find_path(event, goal_x, goal_y)
    return false if @search_frame == Graphics.frame_count
    @search_frame = Graphics.frame_count
    width = $game_map.width
    occupied = {}
    for other in $game_map.events.values
      next if other.through or other.equal?(event)
      occupied[other.y * width + other.x] = true
    end
    goal = goal_y * width + goal_x
    occupied.delete(goal)
    start = event.y * width + event.x
    came_from = {start => nil}
    cost = {start => 0}
    closed = {}
    estimate = (event.x - goal_x).abs + (event.y - goal_y).abs
    # Tiles sorted by estimated total length
    open = {estimate => [start]}
    length = estimate
    SEARCH_LIMIT.times do
      while open[length] == nil or open[length].empty?
        open.delete(length)
        return nil if open.empty?
        length = open.keys.min
      end
      tile = open[length].pop
      if tile == goal
        path = []
        while came_from[tile] != nil
          tile, direction = came_from[tile]
          path.unshift(direction)
        end
        return path
      end
      next if closed[tile]
      closed[tile] = true
      x = tile % width
      y = tile / width
      for d in [2, 4, 6, 8]
        next unless walkable?(x, y, d)
        new_x = x + (d == 6 ? 1 : d == 4 ? -1 : 0)
        new_y = y + (d == 2 ? 1 : d == 8 ? -1 : 0)
        new_tile = new_y * width + new_x
        next if occupied[new_tile] or closed[new_tile]
        new_cost = cost[tile] + 1
        next if cost[new_tile] != nil and cost[new_tile] <= new_cost
        cost[new_tile] = new_cost
        came_from[new_tile] = [tile, d]
        total = new_cost + (new_x - goal_x).abs + (new_y - goal_y).abs
        open[total] = [] if open[total] == nil
        open[total].push(new_tile)
        length = total if total < length
      end
    end
    return nil
  end
  #--------------------------------------------------------------------------
  # * Get Drawn Graphic (balloons and projectiles)
  #--------------------------------------------------------------------------
  def self.bitmap(name)
    if @bitmaps[name] == nil or @bitmaps[name].disposed?
      if PROJECTILES[name] != nil
        @bitmaps[name] = draw_projectile(PROJECTILES[name][0])
      else
        @bitmaps[name] = draw_balloon(name)
      end
    end
    return @bitmaps[name]
  end
  #--------------------------------------------------------------------------
  # * Draw Balloon
  #--------------------------------------------------------------------------
  def self.draw_balloon(text)
    bitmap = Bitmap.new(24, 28)
    border = Color.new(32, 32, 48)
    white = Color.new(255, 255, 255)
    bitmap.fill_rect(3, 0, 18, 22, border)
    bitmap.fill_rect(1, 2, 22, 18, border)
    bitmap.fill_rect(9, 22, 6, 2, border)
    bitmap.fill_rect(10, 24, 4, 2, border)
    bitmap.fill_rect(4, 2, 16, 18, white)
    bitmap.fill_rect(3, 3, 18, 16, white)
    bitmap.fill_rect(11, 20, 2, 4, white)
    bitmap.font.name = "Arial"
    bitmap.font.size = 22
    bitmap.font.bold = true
    bitmap.font.color = Color.new(208, 32, 32)
    bitmap.draw_text(0, 0, 24, 22, text, 1)
    return bitmap
  end
  #--------------------------------------------------------------------------
  # * Draw Projectile
  #--------------------------------------------------------------------------
  def self.draw_projectile(color)
    size = 22
    bitmap = Bitmap.new(size, size)
    center = (size - 1) / 2.0
    for x in 0...size
      for y in 0...size
        # The bright core is slightly above the center
        rate = Math.sqrt((x - center) ** 2 + (y - center) ** 2) / center
        next if rate >= 1
        core = Math.sqrt((x - center) ** 2 + (y - center + 2) ** 2) / center
        light = [1 - core * 1.3, 0].max
        alpha = [(1 - rate) * 3, 1].min * 255
        bitmap.set_pixel(x, y, Color.new(
          color.red + (255 - color.red) * light,
          color.green + (255 - color.green) * light,
          color.blue + (255 - color.blue) * light, alpha))
      end
    end
    return bitmap
  end
end

#==============================================================================
# ** MapEnemies::Settings
#------------------------------------------------------------------------------
#  This class reads the settings from the comments of an event page.
#==============================================================================
class MapEnemies::Settings
  #--------------------------------------------------------------------------
  # * Public Instance Variables
  #--------------------------------------------------------------------------
  attr_reader   :troops                   # troop IDs
  attr_reader   :sight                    # sight distance
  attr_reader   :around                   # notices the player on all sides
  attr_reader   :chase                    # chase distance
  attr_reader   :speed                    # chase speed (nil: automatic)
  attr_reader   :shoot                    # shooting distance (0: no shots)
  attr_reader   :projectile               # projectile name
  attr_reader   :interval                 # frames between shots
  attr_reader   :drops                    # [kind, ID, amount, chance]
  attr_reader   :respawn                  # -1: never, 0: map, or seconds
  attr_reader   :switch                   # self switch, switch ID or nil
  attr_reader   :escape                   # escape possible
  attr_reader   :lose                     # defeat possible
  #--------------------------------------------------------------------------
  # * Read Settings (nil if the page is not an enemy)
  #--------------------------------------------------------------------------
  def self.read(event, list)
    # Codes 108 and 355 start a comment or a script command, codes 408 and
    # 655 are their following lines. Script commands are read as well because
    # both windows are easily confused; enemies never run their commands.
    comments = []
    for command in list
      case command.code
      when 108, 355
        comments.push(command.parameters[0].to_s)
      when 408, 655
        comments[-1] += "\n" + command.parameters[0].to_s if comments[-1] != nil
      end
    end
    text = comments.join("\n")
    if text =~ /<enemy>(.*)<\/enemy>/mi
      # With a closing tag, the settings may extend over several comments
      text = $1.gsub(/<\/?enemy>/i, "\n")
    else
      parts = []
      for comment in comments
        parts.push($1) if comment =~ /<enemy>(.*)\z/mi
      end
      return nil if parts.empty?
      text = parts.join("\n")
    end
    settings = new(event, text)
    return settings.troops.empty? ? nil : settings
  end
  #--------------------------------------------------------------------------
  # * Object Initialization
  #--------------------------------------------------------------------------
  def initialize(event, text)
    @event = event
    @troops = []
    @sight = MapEnemies::DEFAULT_SIGHT
    @around = false
    @chase = MapEnemies::DEFAULT_CHASE
    @speed = nil
    @shoot = 0
    @projectile = "Fireball"
    @interval = (MapEnemies::DEFAULT_SHOT_INTERVAL * 40).round
    @drops = []
    @respawn = 0
    @switch = nil
    @escape = true
    @lose = false
    for line in text.split(/[\n;]/)
      line = line.strip
      next if line == ""
      if line =~ /\A(\w+)\s*:\s*(.+)\z/
        read_setting($1.downcase, $2.strip, line)
      else
        warn(line)
      end
    end
    warn("troop (for example troop: 1)") if @troops.empty?
  end
  #--------------------------------------------------------------------------
  # * Read One Setting
  #--------------------------------------------------------------------------
  def read_setting(key, value, line)
    case key
    when "troop"
      for id in value.scan(/\d+/)
        if id.to_i > 0 and $data_troops[id.to_i] != nil
          @troops.push(id.to_i)
        else
          warn(line)
        end
      end
    when "sight"
      @sight = value.to_i
    when "view"
      @around = (value.downcase == "around")
    when "chase"
      @chase = value.to_i
    when "speed"
      @speed = [[value.to_i, 1].max, 6].min
    when "shoot"
      distance, name, seconds = value.split(",")
      @shoot = distance.to_i
      @projectile = name.strip if name != nil
      if seconds != nil
        @interval = [(seconds.to_f * 40).round, 20].max
      end
    when "drop"
      read_drop(value, line)
    when "respawn"
      if value.downcase == "never"
        @respawn = -1
      elsif value.to_i > 0
        @respawn = value.to_i
      end
    when "switch"
      if value =~ /\A[A-D]\z/i
        @switch = value.upcase
      elsif value.to_i > 0
        @switch = value.to_i
      else
        warn(line)
      end
    when "escape"
      @escape = (value.downcase != "no")
    when "lose"
      @lose = (value.downcase == "yes")
    else
      warn(line)
    end
  end
  #--------------------------------------------------------------------------
  # * Read Drop
  #--------------------------------------------------------------------------
  def read_drop(value, line)
    pattern = /\A(item|weapon|armor|gold)\s+(\d+)(\s*x\s*(\d+))?(\s*,\s*(\d+)\s*%?)?\z/i
    unless value =~ pattern
      warn(line)
      return
    end
    kind = $1.downcase
    id = $2.to_i
    amount = $4 == nil ? 1 : $4.to_i
    chance = $6 == nil ? 100 : $6.to_i
    if kind == "gold"
      @drops.push([kind, 0, id * amount, chance])
    elsif id > 0 and MapEnemies.data(kind, id) != nil
      @drops.push([kind, id, amount, chance])
    else
      warn(line)
    end
  end
  #--------------------------------------------------------------------------
  # * Report an Incorrect Setting (only in playtests)
  #--------------------------------------------------------------------------
  def warn(line)
    return unless $DEBUG
    print(sprintf("Map Enemy System\n\nMap %03d, event %03d:\n" +
      "Missing or incorrect setting: %s", $game_map.map_id, @event.id, line))
  end
end

#==============================================================================
# ** MapEnemies::Brain
#------------------------------------------------------------------------------
#  This class controls the behavior of one enemy.
#==============================================================================
class MapEnemies::Brain
  #--------------------------------------------------------------------------
  # * Public Instance Variables
  #--------------------------------------------------------------------------
  attr_reader   :event                    # event (Game_Event)
  attr_reader   :settings                 # settings
  attr_reader   :state                    # :idle, :alert, :chase, :return
                                          # or :stun
  attr_reader   :balloon                  # balloon text or nil
  attr_reader   :balloon_time             # remaining balloon time
  #--------------------------------------------------------------------------
  # * Object Initialization
  #--------------------------------------------------------------------------
  def initialize(event, settings)
    @event = event
    @settings = settings
    @state = :idle
    @timer = 0
    @pause = 0
    @cooldown = 0
    @lost_time = 0
    @stuck_time = 0
    @ignore_time = 0
    @origin = nil
    @path = nil
    @path_steps = 0
    @search_wait = 0
    @balloon = nil
    @balloon_time = 0
    @event.map_enemy_speed = nil
  end
  #--------------------------------------------------------------------------
  # * Determine if the Movement of the Event Page is Suspended
  #--------------------------------------------------------------------------
  def controls?
    return (@state != :idle or $game_temp.battle_calling)
  end
  #--------------------------------------------------------------------------
  # * Show Balloon
  #--------------------------------------------------------------------------
  def show_balloon(text)
    @balloon = text
    @balloon_time = 40
  end
  #--------------------------------------------------------------------------
  # * Frame Update
  #--------------------------------------------------------------------------
  def update
    if @balloon_time > 0
      @balloon_time -= 1
      @balloon = nil if @balloon_time == 0
    end
    return if MapEnemies.paused?
    @cooldown -= 1 if @cooldown > 0
    @ignore_time -= 1 if @ignore_time > 0
    if @pause > 0
      @pause -= 1
      return
    end
    return if @event.jumping? or @event.move_route_forcing
    if @event.x == $game_player.x and @event.y == $game_player.y
      return if contact(:enemy)
    end
    case @state
    when :idle
      notice if check_sight
    when :alert
      update_alert
    when :chase
      update_chase
    when :return
      update_return
    when :stun
      update_stun
    end
  end
  #--------------------------------------------------------------------------
  # * Check Sight (not in every frame to save time)
  #--------------------------------------------------------------------------
  def check_sight
    return false if @ignore_time > 0
    return false if (Graphics.frame_count + @event.id) % 4 != 0
    return sees_player?(@settings.sight, @settings.around)
  end
  #--------------------------------------------------------------------------
  # * Determine if the Player is Visible
  #     distance : sight distance
  #     around   : true if the direction does not matter
  #--------------------------------------------------------------------------
  def sees_player?(distance, around)
    return false if $game_player.transparent
    dx = $game_player.x - @event.x
    dy = $game_player.y - @event.y
    return false if dx * dx + dy * dy > distance * distance
    unless around
      case @event.direction
      when 2
        front = dy
        side = dx
      when 4
        front = -dx
        side = dy
      when 6
        front = dx
        side = dy
      else
        front = -dy
        side = dx
      end
      return false if front <= 0 or side.abs > front
    end
    return MapEnemies.clear_line?(@event.x, @event.y,
      $game_player.x, $game_player.y)
  end
  #--------------------------------------------------------------------------
  # * Notice the Player
  #--------------------------------------------------------------------------
  def notice
    if @origin == nil
      @origin = [@event.x, @event.y]
      @origin_direction = @event.direction
    end
    @state = :alert
    @timer = MapEnemies::NOTICE_FRAMES
    @event.turn_toward_player
    show_balloon("!")
    MapEnemies.play_se(MapEnemies::NOTICE_SE)
  end
  #--------------------------------------------------------------------------
  # * Update: Player Noticed
  #--------------------------------------------------------------------------
  def update_alert
    @timer -= 1
    return if @timer > 0
    @state = :chase
    @path = nil
    @lost_time = 0
    @stuck_time = 0
    speed = @settings.speed
    speed = [@event.map_enemy_page.move_speed + 1, 6].min if speed == nil
    @event.map_enemy_speed = speed
  end
  #--------------------------------------------------------------------------
  # * Update: Chase and Shoot
  #--------------------------------------------------------------------------
  def update_chase
    visible = sees_player?([@settings.sight, @settings.shoot].max + 2, true)
    @lost_time = visible ? 0 : @lost_time + 1
    if @lost_time > MapEnemies::LOSE_FRAMES or beyond_range?
      give_up
      return
    end
    return if @event.moving?
    if visible and @settings.shoot > 0 and @cooldown == 0 and
       sees_player?(@settings.shoot, true)
      shoot
      return
    end
    if @settings.chase == 0
      @event.turn_toward_player if visible
      return
    end
    walk_to($game_player.x, $game_player.y)
    give_up if @stuck_time > MapEnemies::LOSE_FRAMES
  end
  #--------------------------------------------------------------------------
  # * Determine if the Chase has Gone Too Far
  #--------------------------------------------------------------------------
  def beyond_range?
    return false if @settings.chase == 0
    return (distance_to_origin(@event) >= @settings.chase and
            distance_to_origin($game_player) > @settings.chase)
  end
  def distance_to_origin(character)
    dx = character.x - @origin[0]
    dy = character.y - @origin[1]
    return Math.sqrt(dx * dx + dy * dy)
  end
  #--------------------------------------------------------------------------
  # * Shoot
  #--------------------------------------------------------------------------
  def shoot
    @event.turn_toward_player
    @cooldown = @settings.interval
    @pause = 12
    MapEnemies.projectiles.push(MapEnemies::Projectile.new(self))
  end
  #--------------------------------------------------------------------------
  # * Give Up
  #--------------------------------------------------------------------------
  def give_up
    show_balloon("?")
    @pause = 40
    start_return
  end
  def start_return
    @state = :return
    @path = nil
    @stuck_time = 0
    @ignore_time = 60
    @event.map_enemy_speed = nil
  end
  #--------------------------------------------------------------------------
  # * Update: Return to the Place Where the Player was Noticed
  #--------------------------------------------------------------------------
  def update_return
    if check_sight and (@settings.chase == 0 or
       distance_to_origin($game_player) <= @settings.chase)
      notice
      return
    end
    return if @event.moving?
    if @event.x == @origin[0] and @event.y == @origin[1]
      @event.map_enemy_turn(@origin_direction)
      finish_return
    else
      walk_to(@origin[0], @origin[1])
      # Stay here if the way back is blocked
      finish_return if @stuck_time > MapEnemies::LOSE_FRAMES
    end
  end
  def finish_return
    @state = :idle
    @origin = nil
  end
  #--------------------------------------------------------------------------
  # * Stun (after a battle that was not won)
  #--------------------------------------------------------------------------
  def stun
    @state = :stun
    @timer = MapEnemies::STUN_FRAMES
    @path = nil
    @balloon = nil
    @balloon_time = 0
  end
  def update_stun
    @timer -= 1
    return if @timer > 0
    @origin = [@event.x, @event.y] if @origin == nil
    @origin_direction = @event.direction if @origin_direction == nil
    start_return
  end
  #--------------------------------------------------------------------------
  # * Walk One Step Towards a Tile
  #--------------------------------------------------------------------------
  def walk_to(x, y)
    if @event.through
      direction = straight_direction(x, y)
    else
      @search_wait -= 1 if @search_wait > 0
      if @search_wait == 0 and path_outdated?(x, y)
        path = MapEnemies.find_path(@event, x, y)
        if path != false
          @path = path
          @path_goal = [x, y]
          # A distant goal does not require a new search after every step
          @path_steps = path == nil ? 0 : path.size / 3
          @search_wait = MapEnemies::SEARCH_WAIT if path == nil
        end
      end
      @path_steps -= 1
      direction = @path == nil ? nil : @path.shift
    end
    old_x = @event.x
    old_y = @event.y
    case direction
    when 2
      @event.move_down
    when 4
      @event.move_left
    when 6
      @event.move_right
    when 8
      @event.move_up
    end
    if @event.x == old_x and @event.y == old_y
      @path = nil
      @stuck_time += 1
    else
      @stuck_time = 0
    end
  end
  #--------------------------------------------------------------------------
  # * Determine if a New Path is Needed
  #--------------------------------------------------------------------------
  def path_outdated?(x, y)
    return true if @path == nil or @path.empty?
    return (@path_goal != [x, y] and @path_steps <= 0)
  end
  #--------------------------------------------------------------------------
  # * Get Straight Direction (for enemies that pass through obstacles)
  #--------------------------------------------------------------------------
  def straight_direction(x, y)
    dx = x - @event.x
    dy = y - @event.y
    return nil if dx == 0 and dy == 0
    if dx.abs > dy.abs
      return dx > 0 ? 6 : 4
    end
    return dy > 0 ? 2 : 8
  end
  #--------------------------------------------------------------------------
  # * Contact with the Player
  #     cause : :player, :enemy or :projectile
  #--------------------------------------------------------------------------
  def contact(cause)
    return false if @state == :stun or not MapEnemies.battle_ready?
    MapEnemies.start_battle(self, advantage(cause))
    return true
  end
  #--------------------------------------------------------------------------
  # * Determine the Side with the First Turn
  #--------------------------------------------------------------------------
  def advantage(cause)
    return :enemy if cause == :projectile
    to_player = straight_direction($game_player.x, $game_player.y)
    return nil if to_player == nil
    if cause == :player
      if @state == :alert or @state == :chase
        # An attentive enemy can only be surprised from behind
        return :player if to_player == 10 - @event.direction
      elsif to_player != @event.direction
        return :player
      end
    end
    return :enemy if $game_player.direction == to_player
    return nil
  end
end

#==============================================================================
# ** MapEnemies::Projectile
#------------------------------------------------------------------------------
#  This class handles a projectile that flies towards the player.
#==============================================================================
class MapEnemies::Projectile
  #--------------------------------------------------------------------------
  # * Public Instance Variables
  #--------------------------------------------------------------------------
  attr_reader   :name                     # projectile or character file name
  attr_reader   :real_x                   # map coordinates (tile * 128)
  attr_reader   :real_y
  attr_reader   :direction                # direction for character graphics
  #--------------------------------------------------------------------------
  # * Object Initialization
  #--------------------------------------------------------------------------
  def initialize(brain)
    @brain = brain
    event = brain.event
    @name = brain.settings.projectile
    data = MapEnemies::PROJECTILES[@name]
    speed = (data == nil ? 5 : data[1]) * 4.0
    MapEnemies.play_se(data == nil ? "062-Swing01" : data[2])
    @real_x = event.real_x * 1.0
    @real_y = event.real_y * 1.0
    dx = $game_player.real_x - @real_x
    dy = $game_player.real_y - @real_y
    distance = [Math.sqrt(dx * dx + dy * dy), 1].max
    @speed_x = dx * speed / distance
    @speed_y = dy * speed / distance
    @direction = event.direction
    # Flies a little farther than the shooting distance
    @time = ((brain.settings.shoot + 2) * 128 / speed).to_i
  end
  #--------------------------------------------------------------------------
  # * Determine if Finished
  #--------------------------------------------------------------------------
  def finished?
    return @time <= 0
  end
  #--------------------------------------------------------------------------
  # * Frame Update
  #--------------------------------------------------------------------------
  def update
    return if finished?
    @time -= 1
    @real_x += @speed_x
    @real_y += @speed_y
    if MapEnemies.blocked?(((@real_x + 64) / 128).floor,
                           ((@real_y + 64) / 128).floor)
      @time = 0
    elsif not $game_player.jumping? and
          (@real_x - $game_player.real_x).abs < 64 and
          (@real_y - $game_player.real_y).abs < 64
      @time = 0
      @brain.contact(:projectile)
    end
  end
end

#==============================================================================
# ** Game_System
#------------------------------------------------------------------------------
#  Remembers defeated enemies and drops. Only plain data is saved.
#==============================================================================
class Game_System
  def map_enemies
    @map_enemies = {} if @map_enemies == nil
    return @map_enemies
  end
  def map_drops
    @map_drops = [] if @map_drops == nil
    return @map_drops
  end
end

#==============================================================================
# ** Game_Map
#------------------------------------------------------------------------------
#  Prepares and updates the enemies of the map.
#==============================================================================
class Game_Map
  unless method_defined?(:map_enemy_setup)
    alias map_enemy_setup setup
    alias map_enemy_update update
  end
  def setup(map_id)
    MapEnemies.reset
    map_enemy_setup(map_id)
    MapEnemies.setup_map
  end
  def update
    map_enemy_update
    MapEnemies.update
  end
end

#==============================================================================
# ** Game_Event
#------------------------------------------------------------------------------
#  Hands the control over to the enemy behavior.
#==============================================================================
class Game_Event < Game_Character
  unless method_defined?(:map_enemy_event_update)
    alias map_enemy_event_update update
    alias map_enemy_start start
    alias map_enemy_trigger_touch check_event_trigger_touch
    alias map_enemy_trigger_auto check_event_trigger_auto
  end
  #--------------------------------------------------------------------------
  # * Get Active Event Page
  #--------------------------------------------------------------------------
  def map_enemy_page
    return @page
  end
  #--------------------------------------------------------------------------
  # * Set Movement Speed (nil: speed of the event page)
  #--------------------------------------------------------------------------
  def map_enemy_speed=(speed)
    @move_speed = speed == nil ? @page.move_speed : speed
  end
  #--------------------------------------------------------------------------
  # * Turn in a Direction
  #--------------------------------------------------------------------------
  def map_enemy_turn(direction)
    @direction = direction unless @direction_fix
  end
  #--------------------------------------------------------------------------
  # * Respawn (false if the player is too close or the tile is occupied)
  #--------------------------------------------------------------------------
  def map_enemy_respawn
    distance = [($game_player.x - @event.x).abs,
                ($game_player.y - @event.y).abs].max
    return false if distance < MapEnemies::RESPAWN_DISTANCE
    for event in $game_map.events.values
      if event != self and not event.through and
         event.x == @event.x and event.y == @event.y
        return false
      end
    end
    @erased = false
    moveto(@event.x, @event.y)
    refresh
    return true
  end
  #--------------------------------------------------------------------------
  # * Lock Determinant (suspends the movement of the event page)
  #--------------------------------------------------------------------------
  def lock?
    brain = MapEnemies.brain(self)
    return true if brain != nil and brain.controls?
    return super
  end
  #--------------------------------------------------------------------------
  # * Frame Update
  #--------------------------------------------------------------------------
  def update
    brain = MapEnemies.brain(self)
    brain.update if brain != nil
    map_enemy_event_update
  end
  #--------------------------------------------------------------------------
  # * Event Triggers (enemies start a battle instead of their commands)
  #--------------------------------------------------------------------------
  def start
    brain = MapEnemies.brain(self)
    if brain == nil
      map_enemy_start
    else
      brain.contact(:player)
    end
  end
  def check_event_trigger_touch(x, y)
    brain = MapEnemies.brain(self)
    if brain == nil
      map_enemy_trigger_touch(x, y)
    elsif x == $game_player.x and y == $game_player.y
      brain.contact(:enemy)
    end
  end
  def check_event_trigger_auto
    map_enemy_trigger_auto if MapEnemies.brain(self) == nil
  end
end

#==============================================================================
# ** Game_Player
#------------------------------------------------------------------------------
#  Starts the battle when the player walks into an enemy.
#==============================================================================
class Game_Player < Game_Character
  unless method_defined?(:map_enemy_player_touch)
    alias map_enemy_player_touch check_event_trigger_touch
  end
  def check_event_trigger_touch(x, y)
    for event in $game_map.events.values
      next if event.x != x or event.y != y
      brain = MapEnemies.brain(event)
      return true if brain != nil and brain.contact(:player)
    end
    return map_enemy_player_touch(x, y)
  end
end

#==============================================================================
# ** Sprite_Character
#------------------------------------------------------------------------------
#  Stunned enemies flicker.
#==============================================================================
class Sprite_Character < RPG::Sprite
  unless method_defined?(:map_enemy_sprite_update)
    alias map_enemy_sprite_update update
  end
  def update
    map_enemy_sprite_update
    return unless @character.is_a?(Game_Event)
    brain = MapEnemies.brain(@character)
    if brain != nil and brain.state == :stun and
       Graphics.frame_count % 8 < 4
      self.opacity = @character.opacity / 3
    end
  end
end

#==============================================================================
# ** Sprite_MapEnemyBalloon
#------------------------------------------------------------------------------
#  This sprite shows that an enemy has noticed or lost the player.
#==============================================================================
class Sprite_MapEnemyBalloon < Sprite
  def initialize(viewport, brain)
    super(viewport)
    @brain = brain
    self.ox = 12
    self.oy = 28
    self.z = 2000
    event = brain.event
    if event.tile_id == 0 and event.character_name != ""
      bitmap = RPG::Cache.character(event.character_name, event.character_hue)
      @height = bitmap.height / 4
    else
      @height = 32
    end
    update
  end
  def update
    self.bitmap = MapEnemies.bitmap(@brain.balloon)
    self.x = @brain.event.screen_x
    # Short upward movement at the beginning
    rise = [@brain.balloon_time - 34, 0].max
    self.y = @brain.event.screen_y - @height + rise * 2
  end
end

#==============================================================================
# ** Sprite_MapEnemyProjectile
#------------------------------------------------------------------------------
#  This sprite displays a projectile.
#==============================================================================
class Sprite_MapEnemyProjectile < Sprite
  def initialize(viewport, projectile)
    super(viewport)
    @projectile = projectile
    @count = 0
    @character = (MapEnemies::PROJECTILES[projectile.name] == nil)
    file = @character ? projectile.name : nil
    data = MapEnemies::PROJECTILES[projectile.name]
    if data != nil and data[0].is_a?(String)
      @character = true
      file = data[0]
    end
    if @character
      self.bitmap = RPG::Cache.character(file, 0)
      @width = bitmap.width / 4
      @height = bitmap.height / 4
    else
      self.bitmap = MapEnemies.bitmap(projectile.name)
      @width = bitmap.width
      @height = bitmap.height
    end
    self.ox = @width / 2
    self.oy = @height / 2
    update
  end
  def update
    @count += 1
    if @character
      self.src_rect.set(@count / 4 % 4 * @width,
        (@projectile.direction - 2) / 2 * @height, @width, @height)
    else
      self.zoom_x = self.zoom_y = 1.0 + (@count / 3 % 2) * 0.15
    end
    self.x = (@projectile.real_x - $game_map.display_x + 3) / 4 + 16
    y = (@projectile.real_y - $game_map.display_y + 3) / 4 + 32
    self.y = y - 16
    self.z = y + 31
  end
end

#==============================================================================
# ** Sprite_MapEnemyDrop
#------------------------------------------------------------------------------
#  This sprite displays an item that lies on the map.
#==============================================================================
class Sprite_MapEnemyDrop < Sprite
  def initialize(viewport, drop)
    super(viewport)
    @drop = drop
    @count = 0
    if drop[3] == "gold"
      name = MapEnemies::GOLD_ICON
    else
      data = MapEnemies.data(drop[3], drop[4])
      name = data == nil ? "" : data.icon_name
    end
    self.bitmap = RPG::Cache.icon(name)
    self.ox = bitmap.width / 2
    self.oy = bitmap.height
    update
  end
  def update
    @count += 1 if @count < 36
    # One high and one low bounce
    if @count < 24
      height = Math.sin(Math::PI * @count / 24) * 28
    else
      height = Math.sin(Math::PI * (@count - 24) / 12) * 8
    end
    self.x = (@drop[1] * 128 - $game_map.display_x + 3) / 4 + 16
    y = (@drop[2] * 128 - $game_map.display_y + 3) / 4 + 32
    self.y = y - 4 - height
    self.z = y - 1
  end
end

#==============================================================================
# ** Sprite_MapEnemyLabel
#------------------------------------------------------------------------------
#  This sprite shows the name of a collected item above the player.
#==============================================================================
class Sprite_MapEnemyLabel < Sprite
  def initialize(viewport, label)
    super(viewport)
    @label = label
    self.bitmap = Bitmap.new(240, 26)
    bitmap.font.name = "Arial"
    bitmap.font.size = 18
    bitmap.font.bold = true
    bitmap.font.color = Color.new(0, 0, 0)
    for x, y in [[-1, 0], [1, 0], [0, -1], [0, 1]]
      bitmap.draw_text(x + 1, y + 1, 238, 24, label[0], 1)
    end
    bitmap.font.color = Color.new(255, 255, 255)
    bitmap.draw_text(1, 1, 238, 24, label[0], 1)
    self.ox = 120
    self.oy = 26
    self.z = 2100
    update
  end
  def update
    index = MapEnemies.labels.index(@label)
    return if index == nil
    self.x = $game_player.screen_x
    self.y = $game_player.screen_y - 74 + @label[1] / 3 - index * 20
    self.opacity = @label[1] * 16
  end
  def dispose
    bitmap.dispose
    super
  end
end

#==============================================================================
# ** Spriteset_Map
#------------------------------------------------------------------------------
#  Displays balloons, projectiles, drops and item names.
#==============================================================================
class Spriteset_Map
  unless method_defined?(:map_enemy_sprites_update)
    alias map_enemy_sprites_update update
    alias map_enemy_sprites_dispose dispose
  end
  #--------------------------------------------------------------------------
  # * Dispose
  #--------------------------------------------------------------------------
  def dispose
    if @map_enemy_sprites != nil
      for sprite in @map_enemy_sprites.values
        sprite.dispose
      end
      @map_enemy_sprites = nil
    end
    map_enemy_sprites_dispose
  end
  #--------------------------------------------------------------------------
  # * Frame Update
  #--------------------------------------------------------------------------
  def update
    map_enemy_sprites_update
    @map_enemy_sprites = {} if @map_enemy_sprites == nil
    old_sprites = @map_enemy_sprites
    @map_enemy_sprites = {}
    keep_sprites(old_sprites, MapEnemies.balloons, Sprite_MapEnemyBalloon)
    keep_sprites(old_sprites, MapEnemies.projectiles,
      Sprite_MapEnemyProjectile)
    keep_sprites(old_sprites, MapEnemies.drops, Sprite_MapEnemyDrop)
    keep_sprites(old_sprites, MapEnemies.labels, Sprite_MapEnemyLabel)
    for sprite in old_sprites.values
      sprite.dispose
    end
  end
  #--------------------------------------------------------------------------
  # * Update Existing Sprites and Create Missing Ones
  #--------------------------------------------------------------------------
  def keep_sprites(old_sprites, objects, sprite_class)
    for object in objects
      sprite = old_sprites.delete(object.__id__)
      if sprite == nil
        sprite = sprite_class.new(@viewport1, object)
      else
        sprite.update
      end
      @map_enemy_sprites[object.__id__] = sprite
    end
  end
end

#==============================================================================
# ** Scene_Map
#------------------------------------------------------------------------------
#  Passes the first turn on to the battle.
#==============================================================================
class Scene_Map
  unless method_defined?(:map_enemy_call_battle)
    alias map_enemy_call_battle call_battle
  end
  def call_battle
    MapEnemies.prepare_battle
    map_enemy_call_battle
  end
end

#==============================================================================
# ** Scene_Battle
#------------------------------------------------------------------------------
#  Gives the first turn to one side.
#==============================================================================
class Scene_Battle
  unless method_defined?(:map_enemy_start_phase1)
    alias map_enemy_start_phase1 start_phase1
    alias map_enemy_start_phase2 start_phase2
    alias map_enemy_start_phase4 start_phase4
  end
  #--------------------------------------------------------------------------
  # * Start Pre-Battle Phase
  #--------------------------------------------------------------------------
  def start_phase1
    map_enemy_start_phase1
    return if MapEnemies.advantage == nil
    if MapEnemies.advantage == :player
      @help_window.set_text(MapEnemies::TEXT_PLAYER_FIRST, 1)
    else
      @help_window.set_text(MapEnemies::TEXT_ENEMY_FIRST, 1)
    end
    @wait_count = 50
  end
  #--------------------------------------------------------------------------
  # * Start Party Command Phase
  #--------------------------------------------------------------------------
  def start_phase2
    @help_window.visible = false if MapEnemies.advantage != nil
    map_enemy_start_phase2
    # The enemies act before the first command
    if MapEnemies.advantage == :enemy and @phase == 2
      start_phase4
    end
  end
  #--------------------------------------------------------------------------
  # * Start Main Phase
  #--------------------------------------------------------------------------
  def start_phase4
    map_enemy_start_phase4
    case MapEnemies.advantage
    when :player
      @action_battlers.delete_if {|battler| battler.is_a?(Game_Enemy) }
    when :enemy
      @action_battlers.delete_if {|battler| battler.is_a?(Game_Actor) }
    end
    MapEnemies.advantage = nil
  end
end
