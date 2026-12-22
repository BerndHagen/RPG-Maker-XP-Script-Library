#==============================================================================
# ** Side-View Battle System
#------------------------------------------------------------------------------
#  Shows battles from the side, using the 4x4 character graphics
#  (Graphics/Characters) for the party and the enemies instead of the large
#  battler pictures. Melee fighters walk up to their target and strike,
#  while spell casters, archers and gunners act from a distance.
#
#  Installation:
#    Insert a new script entry above Main and paste this script into it.
#    Scene_Battle and the other default scripts stay as they are.
#
#  Enemy graphics:
#    An enemy uses the character graphic that has the same file name as its
#    battler graphic (e.g. 051-Undead01). Other graphics can be assigned in
#    ENEMY_CHARACTERS. If no character graphic is found, the battler picture
#    is shown and moves in the same way. Pictures larger than
#    BATTLER_MAX_SIZE are scaled down to fit the battlefield.
#
#  Melee or ranged:
#    Normal attacks : melee, except RANGED_WEAPONS and RANGED_ENEMIES
#    Skills         : melee if the skill has an ATK-F value above 0 in the
#                     database and the user does not hold a ranged weapon
#    Items          : always used from a distance
#==============================================================================

module SideView
  #--------------------------------------------------------------------------
  # * Configuration: Melee and Ranged Actions (database IDs)
  #--------------------------------------------------------------------------
  RANGED_WEAPONS = (17..24).to_a      # Bows and guns of the default database
  RANGED_ENEMIES = []                 # Enemies attacking from a distance
  MELEE_SKILLS = []                   # Skills that always walk to the target
  RANGED_SKILLS = []                  # Skills that never walk to the target
  #--------------------------------------------------------------------------
  # * Configuration: Enemy Graphics
  #     enemy ID => character file name, e.g. { 1 => "053-Undead03" }
  #--------------------------------------------------------------------------
  ENEMY_CHARACTERS = {}
  #--------------------------------------------------------------------------
  # * Configuration: Formation (battlefield is 640 x 320, y is at the feet)
  #--------------------------------------------------------------------------
  ACTOR_X = 510                       # Center of the party
  ENEMY_X = 150                       # Center of the enemy group
  CENTER_Y = 240                      # Vertical center of both groups
  ROW_SPACING = 40                    # Vertical distance between battlers
  FORMATION_HEIGHT = 126              # Maximum height of a formation
  ROW_SLANT = 20                      # Horizontal shift from row to row
  CLASS_POSITION_SHIFT = 20           # Shift per class position (front/rear)
  ENEMY_COLUMN_SIZE = 4               # Enemies per column
  ENEMY_COLUMN_SPACING = 96           # Distance between enemy columns
  USE_TROOP_POSITIONS = false         # true: positions from the Troops tab
  #--------------------------------------------------------------------------
  # * Configuration: Movement (RPG Maker XP runs at 40 frames per second)
  #--------------------------------------------------------------------------
  MOVE_SPEED = 10                     # Pixels per frame
  STEP_DISTANCE = 32                  # Step forward for commands and spells
  TARGET_GAP = 4                      # Space between attacker and target
  LUNGE_DISTANCE = 16                 # Forward thrust of a melee strike
  RECOIL_DISTANCE = 10                # Knockback when hit, sidestep on a miss
  WALK_FRAMES = 4                     # Frames per walking pattern
  IDLE_FRAMES = 12                    # Frames per idle pattern (0: no motion)
  #--------------------------------------------------------------------------
  # * Configuration: Display
  #--------------------------------------------------------------------------
  BATTLER_MAX_SIZE = 96               # Longest side of battler pictures in
                                      # pixels (0: always original size)
  ANIMATION_SCALE = 0.6               # Size of battle animations (1.0: full)
  COMMAND_X = 244                     # Position of the actor command window
  COMMAND_Y = 160
  #--------------------------------------------------------------------------
  # * Character Graphic Rows
  #--------------------------------------------------------------------------
  DOWN = 0
  LEFT = 1
  RIGHT = 2

  @motions = nil
  #--------------------------------------------------------------------------
  # * Start and End of Battle
  #--------------------------------------------------------------------------
  def self.start
    @motions = {}
  end
  def self.finish
    @motions = nil
  end
  def self.active?
    return @motions != nil
  end
  #--------------------------------------------------------------------------
  # * Get Motion
  #     battler : battler (kept outside the battler to keep save files clean)
  #--------------------------------------------------------------------------
  def self.motion(battler)
    @motions[battler] = Motion.new(battler) if @motions[battler] == nil
    return @motions[battler]
  end
  #--------------------------------------------------------------------------
  # * Frame Update
  #--------------------------------------------------------------------------
  def self.update
    return unless active?
    for motion in @motions.values
      motion.update
    end
  end
  #--------------------------------------------------------------------------
  # * Direction to the Opposing Side (-1: left, 1: right)
  #--------------------------------------------------------------------------
  def self.forward(battler)
    return battler.is_a?(Game_Actor) ? -1 : 1
  end
  #--------------------------------------------------------------------------
  # * Get Home Position (nil if the battler has left the party)
  #--------------------------------------------------------------------------
  def self.home(battler)
    return nil if battler.index == nil
    if battler.is_a?(Game_Actor)
      row = battler.index - ($game_party.actors.size - 1) / 2.0
      x = ACTOR_X + row * ROW_SLANT
      x += $data_classes[battler.class_id].position * CLASS_POSITION_SHIFT
      return [x, CENTER_Y + row * row_spacing($game_party.actors.size)]
    end
    return battler.troop_position if USE_TROOP_POSITIONS
    count = $game_troop.enemies.size
    columns = (count - 1) / ENEMY_COLUMN_SIZE + 1
    column = battler.index / ENEMY_COLUMN_SIZE
    rows = [count - column * ENEMY_COLUMN_SIZE, ENEMY_COLUMN_SIZE].min
    row = battler.index % ENEMY_COLUMN_SIZE - (rows - 1) / 2.0
    x = ENEMY_X - row * ROW_SLANT
    x += ((columns - 1) / 2.0 - column) * ENEMY_COLUMN_SPACING
    return [x, CENTER_Y + row * row_spacing(rows)]
  end
  #--------------------------------------------------------------------------
  # * Get Vertical Distance Between Rows
  #--------------------------------------------------------------------------
  def self.row_spacing(rows)
    return 0 if rows < 2
    return [ROW_SPACING, FORMATION_HEIGHT / (rows - 1.0)].min
  end
  #--------------------------------------------------------------------------
  # * Determine if Current Action is Melee
  #--------------------------------------------------------------------------
  def self.melee?(battler)
    action = battler.current_action
    if battler.is_a?(Game_Actor)
      ranged = RANGED_WEAPONS.include?(battler.weapon_id)
    else
      ranged = RANGED_ENEMIES.include?(battler.id)
    end
    case action.kind
    when 0  # basic
      return (action.basic == 0 and not ranged)
    when 1  # skill
      return true if MELEE_SKILLS.include?(action.skill_id)
      return false if RANGED_SKILLS.include?(action.skill_id)
      skill = $data_skills[action.skill_id]
      return (skill.atk_f > 0 and [1, 2].include?(skill.scope) and not ranged)
    end
    return false
  end
  #--------------------------------------------------------------------------
  # * Load Graphic
  #     Returns the bitmap and whether it is a 4x4 character graphic
  #--------------------------------------------------------------------------
  def self.load_graphic(battler)
    if battler.is_a?(Game_Actor)
      name = battler.character_name
      hue = battler.character_hue
    else
      name = ENEMY_CHARACTERS[battler.id]
      hue = name == nil ? battler.battler_hue : 0
      name = battler.battler_name if name == nil
    end
    if name != ""
      begin
        return [RPG::Cache.character(name, hue), true]
      rescue Errno::ENOENT
        # No character graphic with this name: use the battler picture
      end
    end
    bitmap = RPG::Cache.battler(battler.battler_name, battler.battler_hue)
    return [bitmap, false]
  end
  #--------------------------------------------------------------------------
  # * Get Zoom of a Battler Picture (never enlarged)
  #--------------------------------------------------------------------------
  def self.battler_zoom(bitmap)
    size = [bitmap.width, bitmap.height].max
    return 1.0 if BATTLER_MAX_SIZE == 0 or size <= BATTLER_MAX_SIZE
    return BATTLER_MAX_SIZE * 1.0 / size
  end
  #--------------------------------------------------------------------------
  # * Get Index of the Next Battler in the Pressed Direction
  #     battlers : selectable battlers
  #     current  : currently selected battler
  #--------------------------------------------------------------------------
  def self.select(battlers, current)
    dx = dy = 0
    dx = 1 if Input.repeat?(Input::RIGHT)
    dx = -1 if Input.repeat?(Input::LEFT)
    dy = 1 if dx == 0 and Input.repeat?(Input::DOWN)
    dy = -1 if dx == 0 and Input.repeat?(Input::UP)
    return current if dx == 0 and dy == 0
    return neighbor(battlers, current, dx, dy)
  end
  #--------------------------------------------------------------------------
  # * Get Nearest Battler in a Direction (wraps around at the edge)
  #--------------------------------------------------------------------------
  def self.neighbor(battlers, current, dx, dy)
    x, y = home(current)
    ahead = []
    behind = []
    for battler in battlers
      next if battler == current
      bx, by = home(battler)
      along = (bx - x) * dx + (by - y) * dy
      aside = ((bx - x) * dy).abs + ((by - y) * dx).abs
      if along > 0
        ahead.push([along + aside * 2, battler.index, battler])
      else
        behind.push([along + aside * 2, battler.index, battler])
      end
    end
    list = ahead.empty? ? behind : ahead
    return current if list.empty?
    return list.sort {|a, b| a[0, 2] <=> b[0, 2] }[0][2]
  end
end

#==============================================================================
# ** SideView::Motion
#------------------------------------------------------------------------------
#  This class handles position, direction and walking pattern of one battler.
#==============================================================================
class SideView::Motion
  #--------------------------------------------------------------------------
  # * Public Instance Variables
  #--------------------------------------------------------------------------
  attr_reader   :x                        # ground position
  attr_reader   :y
  attr_reader   :facing                   # row of the character graphic
  attr_reader   :pattern                  # column of the character graphic
  attr_accessor :width                    # size of the displayed graphic
  attr_accessor :height
  #--------------------------------------------------------------------------
  # * Object Initialization
  #--------------------------------------------------------------------------
  def initialize(battler)
    @battler = battler
    @x, @y = SideView.home(battler) || [0, 0]
    @goal = nil
    @forward = 0
    @in_front = false
    @width = 32
    @height = 48
    @pattern = 0
    @count = rand(24)
    @kick_x = @kick_y = 0
    @kick_time = @kick_duration = 0
    face_forward
  end
  #--------------------------------------------------------------------------
  # * Get Screen Coordinates
  #--------------------------------------------------------------------------
  def screen_x
    return (@x + @kick_x * kick_rate).round
  end
  def screen_y
    return (@y + @kick_y * kick_rate).round
  end
  def screen_z
    return @y.round + (@in_front ? 2 : 1)
  end
  #--------------------------------------------------------------------------
  # * Get Destination (nil goal: home position)
  #--------------------------------------------------------------------------
  def destination
    return @goal if @goal != nil
    x, y = SideView.home(@battler) || [@x, @y]
    return [x + @forward, y]
  end
  #--------------------------------------------------------------------------
  # * Determine if Moving
  #--------------------------------------------------------------------------
  def moving?
    return destination != [@x, @y]
  end
  #--------------------------------------------------------------------------
  # * Walk to the Front of the Targets
  #--------------------------------------------------------------------------
  def approach(targets)
    motions = targets.collect {|target| SideView.motion(target) }
    side = SideView.forward(targets[0])
    edges = motions.collect {|motion| motion.x + side * motion.width / 2 }
    edge = side > 0 ? edges.max : edges.min
    total = 0
    for motion in motions
      total += motion.y
    end
    @goal = [edge + side * (SideView::TARGET_GAP + @width / 2),
             total / motions.size]
    @in_front = true
    @strike_side = -side
    face(@goal[0] - @x)
  end
  #--------------------------------------------------------------------------
  # * Step Forward
  #--------------------------------------------------------------------------
  def step_forward
    @goal = nil
    @forward = SideView.forward(@battler) * SideView::STEP_DISTANCE
  end
  #--------------------------------------------------------------------------
  # * Return to Home Position
  #--------------------------------------------------------------------------
  def return_home
    @goal = nil
    @forward = 0
  end
  #--------------------------------------------------------------------------
  # * Strike the Target, Take a Hit, Dodge
  #--------------------------------------------------------------------------
  def strike
    face(@strike_side)
    kick(@strike_side * SideView::LUNGE_DISTANCE, 0, 10)
  end
  def recoil
    kick(-SideView.forward(@battler) * SideView::RECOIL_DISTANCE, 0, 12)
  end
  def dodge
    kick(-SideView.forward(@battler) * SideView::RECOIL_DISTANCE * 2, 0, 16)
  end
  #--------------------------------------------------------------------------
  # * Celebrate Victory
  #--------------------------------------------------------------------------
  def celebrate
    return_home
    @celebrating = true
    @facing = SideView::DOWN
    kick(0, -16, 16)
  end
  #--------------------------------------------------------------------------
  # * Frame Update
  #--------------------------------------------------------------------------
  def update
    @kick_time -= 1 if @kick_time > 0
    if moving?
      update_move
      animate(SideView::WALK_FRAMES)
    elsif @battler.dead? or @battler.restriction == 4
      @pattern = 0
    else
      animate(SideView::IDLE_FRAMES)
    end
  end
  #--------------------------------------------------------------------------
  # * Update Movement
  #--------------------------------------------------------------------------
  def update_move
    goal_x, goal_y = destination
    dx = goal_x - @x
    dy = goal_y - @y
    distance = Math.sqrt(dx * dx + dy * dy)
    if distance <= SideView::MOVE_SPEED
      @x = goal_x
      @y = goal_y
      arrive
    else
      @x += dx * SideView::MOVE_SPEED / distance
      @y += dy * SideView::MOVE_SPEED / distance
      # Short steps back keep facing the opponent
      face(dx) if @goal != nil or dx.abs > SideView::STEP_DISTANCE
    end
  end
  #--------------------------------------------------------------------------
  # * Arrive at the Destination
  #--------------------------------------------------------------------------
  def arrive
    if @goal != nil
      face(@strike_side)
    else
      @in_front = false
      face_forward
    end
  end
  #--------------------------------------------------------------------------
  # * Update Walking Pattern
  #--------------------------------------------------------------------------
  def animate(frames)
    if frames == 0
      @pattern = 0
      return
    end
    @count += 1
    if @count >= frames
      @count = 0
      @pattern = (@pattern + 1) % 4
    end
  end
  #--------------------------------------------------------------------------
  # * Turn Around
  #--------------------------------------------------------------------------
  def face(dx)
    return if dx == 0
    @facing = dx < 0 ? SideView::LEFT : SideView::RIGHT
  end
  def face_forward
    if @celebrating
      @facing = SideView::DOWN
    else
      face(SideView.forward(@battler))
    end
  end
  #--------------------------------------------------------------------------
  # * Short Movement Away from the Position and Back
  #--------------------------------------------------------------------------
  def kick(x, y, duration)
    @kick_x = x
    @kick_y = y
    @kick_time = @kick_duration = duration
  end
  def kick_rate
    return 0 if @kick_time == 0
    return Math.sin(Math::PI * @kick_time / @kick_duration)
  end
end

#==============================================================================
# ** Game_Actor
#------------------------------------------------------------------------------
#  Screen coordinates follow the side-view motion during battle.
#==============================================================================
class Game_Actor < Game_Battler
  unless method_defined?(:sideview_screen_x)
    alias sideview_screen_x screen_x
    alias sideview_screen_y screen_y
    alias sideview_screen_z screen_z
  end
  def screen_x
    return sideview_screen_x unless SideView.active?
    return SideView.motion(self).screen_x
  end
  def screen_y
    return sideview_screen_y unless SideView.active?
    return SideView.motion(self).screen_y
  end
  def screen_z
    return sideview_screen_z unless SideView.active?
    return SideView.motion(self).screen_z
  end
end

#==============================================================================
# ** Game_Enemy
#------------------------------------------------------------------------------
#  Screen coordinates follow the side-view motion during battle.
#==============================================================================
class Game_Enemy < Game_Battler
  unless method_defined?(:sideview_screen_x)
    alias sideview_screen_x screen_x
    alias sideview_screen_y screen_y
    alias sideview_screen_z screen_z
  end
  def screen_x
    return sideview_screen_x unless SideView.active?
    return SideView.motion(self).screen_x
  end
  def screen_y
    return sideview_screen_y unless SideView.active?
    return SideView.motion(self).screen_y
  end
  def screen_z
    return sideview_screen_z unless SideView.active?
    return SideView.motion(self).screen_z
  end
  #--------------------------------------------------------------------------
  # * Get Position from the Troops Tab
  #--------------------------------------------------------------------------
  def troop_position
    return [sideview_screen_x, sideview_screen_y]
  end
end

#==============================================================================
# ** Sprite_Battler
#------------------------------------------------------------------------------
#  Displays the character graphic. Damage, states, animations and all other
#  effects are still handled by the default class.
#==============================================================================
class Sprite_Battler < RPG::Sprite
  FALL_FRAMES = 12                    # Duration of an actor falling down
  #--------------------------------------------------------------------------
  # * Frame Update
  #--------------------------------------------------------------------------
  unless method_defined?(:sideview_update)
    alias sideview_update update
  end
  def update
    if @battler != @sideview_battler
      @sideview_battler = @battler
      @sideview_graphic = nil
      @battler_visible = false
      @fall_count = nil
    end
    if @battler != nil
      update_sideview_graphic
      # Mark the graphic as up to date for the default class
      @battler_name = @battler.battler_name
      @battler_hue = @battler.battler_hue
    end
    sideview_update
    return if @battler == nil
    update_sideview_frame
    update_sideview_pose
    # Actors stand on the battlefield, so they are not dimmed
    if @battler.is_a?(Game_Actor) and @battler_visible and
       @_appear_duration == 0
      self.opacity = 255
    end
  end
  #--------------------------------------------------------------------------
  # * Update Graphic
  #--------------------------------------------------------------------------
  def update_sideview_graphic
    if @battler.is_a?(Game_Actor)
      graphic = [@battler.character_name, @battler.character_hue]
    else
      graphic = [@battler.id]
    end
    graphic.push(@battler.battler_name, @battler.battler_hue)
    return if graphic == @sideview_graphic
    first = @sideview_graphic == nil
    @sideview_graphic = graphic
    self.bitmap, @character = SideView.load_graphic(@battler)
    @cell_width = bitmap.width / (@character ? 4 : 1)
    @cell_height = bitmap.height / (@character ? 4 : 1)
    zoom = @character ? 1.0 : SideView.battler_zoom(bitmap)
    self.zoom_x = self.zoom_y = zoom
    motion = SideView.motion(@battler)
    motion.width = (@cell_width * zoom).round
    motion.height = (@cell_height * zoom).round
    update_sideview_frame
    # Battlers that are hidden or already defeated when they are first shown
    if first and (@battler.hidden or @battler.dead?)
      if @battler.is_a?(Game_Actor) and not @battler.hidden
        @fall_count = FALL_FRAMES
      else
        self.opacity = 0
      end
    end
  end
  #--------------------------------------------------------------------------
  # * Update Direction and Walking Pattern
  #--------------------------------------------------------------------------
  def update_sideview_frame
    if @character
      motion = SideView.motion(@battler)
      self.src_rect.set(motion.pattern * @cell_width,
        motion.facing * @cell_height, @cell_width, @cell_height)
    else
      self.src_rect.set(0, 0, @cell_width, @cell_height)
    end
  end
  #--------------------------------------------------------------------------
  # * Update Pose (standing, or lying on the ground when defeated)
  #--------------------------------------------------------------------------
  def update_sideview_pose
    self.ox = @cell_width / 2
    if @fall_count == nil
      self.oy = @cell_height
      self.angle = 0
      return
    end
    @fall_count += 1 if @fall_count < FALL_FRAMES
    rate = @fall_count * 1.0 / FALL_FRAMES
    self.angle = SideView.forward(@battler) * 90 * rate
    self.oy = @cell_height / 2
    lift = @cell_height / 2 * (1 - rate) + @cell_width / 2 * rate
    self.y = @battler.screen_y - (lift * self.zoom_y).round
  end
  #--------------------------------------------------------------------------
  # * Collapse (defeated actors stay on the battlefield)
  #--------------------------------------------------------------------------
  def collapse
    if @battler.is_a?(Game_Actor)
      @fall_count = 0
    else
      super
    end
  end
  #--------------------------------------------------------------------------
  # * Appear
  #--------------------------------------------------------------------------
  def appear
    @fall_count = nil
    super
  end
  #--------------------------------------------------------------------------
  # * Damage (at the center of the displayed size)
  #--------------------------------------------------------------------------
  def damage(value, critical)
    super
    @_damage_sprite.y += (self.oy / 2 * (1 - self.zoom_y)).round
  end
  #--------------------------------------------------------------------------
  # * Set Animation Sprites (scaled to the size of the characters)
  #--------------------------------------------------------------------------
  def animation_set_sprites(sprites, cell_data, position)
    super
    # Animations for the whole screen keep their size
    return if position == 3
    scale = SideView::ANIMATION_SCALE
    center_x = self.x - self.ox + self.src_rect.width / 2
    center_y = self.y - self.oy + self.src_rect.height / 2
    center_y -= self.src_rect.height / 4 if position == 0
    center_y += self.src_rect.height / 4 if position == 2
    # The default class ignores the zoom of the battler picture
    target_y = self.y + (center_y - self.y) * self.zoom_y
    for sprite in sprites
      next if sprite == nil or not sprite.visible
      sprite.x = center_x + (sprite.x - center_x) * scale
      sprite.y = target_y + (sprite.y - center_y) * scale
      sprite.zoom_x *= scale
      sprite.zoom_y *= scale
    end
  end
end

#==============================================================================
# ** Spriteset_Battle
#------------------------------------------------------------------------------
#  Places the party on the battlefield, in the same viewport as the enemies,
#  so that battlers in front cover the ones behind them.
#==============================================================================
class Spriteset_Battle
  unless method_defined?(:sideview_initialize)
    alias sideview_initialize initialize
    alias sideview_update update
  end
  #--------------------------------------------------------------------------
  # * Object Initialization
  #--------------------------------------------------------------------------
  def initialize
    sideview_initialize
    @actor_sprites.collect! do |sprite|
      sprite.bitmap = nil
      sprite.dispose
      Sprite_Battler.new(@viewport1)
    end
    update
  end
  #--------------------------------------------------------------------------
  # * Frame Update
  #--------------------------------------------------------------------------
  def update
    SideView.update
    sideview_update
  end
end

#==============================================================================
# ** Arrow_Base
#------------------------------------------------------------------------------
#  Points down at the head of the selected battler.
#==============================================================================
class Arrow_Base < Sprite
  #--------------------------------------------------------------------------
  # * Point at a Battler
  #--------------------------------------------------------------------------
  def point_at(battler)
    self.angle = 180
    self.x = battler.screen_x
    # Turned upside down, the arrow covers the area from y + 32 to y + 64
    self.y = battler.screen_y - SideView.motion(battler).height - 64
    # Stay below the help window
    self.y = 32 if self.y < 32
  end
end

#==============================================================================
# ** Arrow_Enemy
#------------------------------------------------------------------------------
#  Selects enemies with all four direction keys.
#==============================================================================
class Arrow_Enemy < Arrow_Base
  #--------------------------------------------------------------------------
  # * Frame Update
  #--------------------------------------------------------------------------
  def update
    super
    targets = $game_troop.enemies.find_all {|enemy| enemy.exist? }
    return if targets.empty?
    @index = targets[0].index unless targets.include?(self.enemy)
    target = SideView.select(targets, self.enemy)
    if target != self.enemy
      $game_system.se_play($data_system.cursor_se)
      @index = target.index
    end
    point_at(target)
  end
end

#==============================================================================
# ** Arrow_Actor
#------------------------------------------------------------------------------
#  Selects party members with all four direction keys.
#==============================================================================
class Arrow_Actor < Arrow_Base
  #--------------------------------------------------------------------------
  # * Frame Update
  #--------------------------------------------------------------------------
  def update
    super
    return if self.actor == nil
    target = SideView.select($game_party.actors, self.actor)
    if target != self.actor
      $game_system.se_play($data_system.cursor_se)
      @index = target.index
    end
    point_at(target)
  end
end

#==============================================================================
# ** Scene_Battle
#------------------------------------------------------------------------------
#  Adds the movements to the steps of the default battle.
#==============================================================================
class Scene_Battle
  unless method_defined?(:sideview_main)
    alias sideview_main main
    alias sideview_phase3_next_actor phase3_next_actor
    alias sideview_phase3_prior_actor phase3_prior_actor
    alias sideview_phase3_setup phase3_setup_command_window
    alias sideview_step2 update_phase4_step2
    alias sideview_step3 update_phase4_step3
    alias sideview_step4 update_phase4_step4
    alias sideview_step5 update_phase4_step5
    alias sideview_step6 update_phase4_step6
    alias sideview_start_phase5 start_phase5
  end
  #--------------------------------------------------------------------------
  # * Main Processing
  #--------------------------------------------------------------------------
  def main
    SideView.start
    sideview_main
    SideView.finish
  end
  #--------------------------------------------------------------------------
  # * Command Input: the Selected Actor Steps Forward
  #--------------------------------------------------------------------------
  def phase3_next_actor
    sideview_phase3_next_actor
    update_command_positions
  end
  def phase3_prior_actor
    sideview_phase3_prior_actor
    update_command_positions
  end
  def update_command_positions
    for actor in $game_party.actors
      if @phase == 3 and actor == @active_battler
        SideView.motion(actor).step_forward
      else
        SideView.motion(actor).return_home
      end
    end
  end
  #--------------------------------------------------------------------------
  # * Actor Command Window Setup (between both groups)
  #--------------------------------------------------------------------------
  def phase3_setup_command_window
    sideview_phase3_setup
    @actor_command_window.x = SideView::COMMAND_X
    @actor_command_window.y = SideView::COMMAND_Y
  end
  #--------------------------------------------------------------------------
  # * Main Phase Step 2 : Start Action
  #--------------------------------------------------------------------------
  def update_phase4_step2
    @sideview_started = false
    @sideview_melee = false
    sideview_step2
  end
  #--------------------------------------------------------------------------
  # * Main Phase Step 3 : Walk to the Target, then Animation for Performer
  #--------------------------------------------------------------------------
  def update_phase4_step3
    unless @sideview_started
      @sideview_started = true
      start_sideview_action
    end
    return if SideView.motion(@active_battler).moving?
    sideview_step3
  end
  #--------------------------------------------------------------------------
  # * Start Movement for the Action
  #--------------------------------------------------------------------------
  def start_sideview_action
    # Guarding, escaping and doing nothing need no movement
    action = @active_battler.current_action
    return if @active_battler.hidden or (action.kind == 0 and action.basic != 0)
    targets = @target_battlers.compact
    # A confused battler can also hit itself
    if SideView.melee?(@active_battler) and not targets.empty? and
       not targets.include?(@active_battler)
      @sideview_melee = true
      SideView.motion(@active_battler).approach(targets)
    else
      SideView.motion(@active_battler).step_forward
    end
  end
  #--------------------------------------------------------------------------
  # * Main Phase Step 4 : Animation for Target
  #--------------------------------------------------------------------------
  def update_phase4_step4
    SideView.motion(@active_battler).strike if @sideview_melee
    sideview_step4
  end
  #--------------------------------------------------------------------------
  # * Main Phase Step 5 : Damage Display
  #--------------------------------------------------------------------------
  def update_phase4_step5
    for target in @target_battlers
      if target.damage == "Miss"
        SideView.motion(target).dodge
      elsif target.damage.is_a?(Numeric) and target.damage > 0
        SideView.motion(target).recoil
      end
    end
    sideview_step5
    SideView.motion(@active_battler).return_home
  end
  #--------------------------------------------------------------------------
  # * Main Phase Step 6 : Wait for the Performer to Return
  #--------------------------------------------------------------------------
  def update_phase4_step6
    return if SideView.motion(@active_battler).moving?
    sideview_step6
  end
  #--------------------------------------------------------------------------
  # * Start After Battle Phase
  #--------------------------------------------------------------------------
  def start_phase5
    sideview_start_phase5
    for actor in $game_party.actors
      SideView.motion(actor).celebrate unless actor.dead?
    end
  end
end
