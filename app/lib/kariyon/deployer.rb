module Kariyon
  class Deployer
    include Singleton

    TIME_FORMAT = '%Y%m%d%H%M'.freeze

    def initialize
      @logger = Logger.new
      @skeleton = Skeleton.new
      @config = Config.instance
    end

    def clean
      if mix_mode?
        if File.exist?(dot_kariyon)
          File.unlink(dot_kariyon)
          @logger.info(action: 'delete', file: dot_kariyon)
        end
        clear_aliases
      else
        FileUtils.rm_rf(dest)
        @logger.info(action: 'delete', dir: dest)
      end
    end

    def create
      unless mix_mode?
        Dir.mkdir(dest, 0o775)
        File.chown(Environment.uid, Environment.gid, dest)
        @logger.info(action: 'create', file: dest)
      end
      update
    rescue => e
      @logger.info(error: e)
      exit 1
    end

    # 毎分の cron から呼ばれる。張ったままでよいリンクには触らない（#306 で毎分になり、
    # 消してから張る間の欠けが 5 倍の頻度になったため）。張り替えは一時名のリンクを rename して入れ替える。
    def update
      @logger.info(action: 'start')
      unless File.exist?(dot_kariyon)
        FileUtils.touch(dot_kariyon)
        File.chown(Environment.uid, Environment.gid, dot_kariyon)
        @logger.info(action: 'touch', file: dot_kariyon)
      end
      links = desired_links
      clear_aliases(except: links.keys)
      links.each {|link, src| replace_link(src, link)}
      @skeleton.copy_to(real_root) unless mix_mode?
      self.session = {recent: @recent}
      log_delay(@recent) if @switched
      @logger.info(action: 'end')
    end

    # 張るべきリンク（リンクの置き場 => 指す先）。
    def desired_links
      return {root_alias => real_root} unless mix_mode?
      return Dir.glob(File.join(real_root, '*')).to_h do |path|
        [File.join(dest, File.basename(path)), path]
      end
    end

    # kariyon が張ったリンク（このサイトのフォルダを指すもの）のうち、except に無いものを消す。
    def clear_aliases(except: [])
      paths = Dir.glob(File.join(dest, '*')).select {|p| File.symlink?(p)}
      paths.push(root_alias) if File.symlink?(root_alias)
      paths.uniq.each do |path|
        next if except.member?(path)
        next unless own_link?(path)
        File.unlink(path)
        @logger.info(action: 'delete', link: path)
      end
    end

    def own_link?(path)
      return File.readlink(path).start_with?(File.join(Environment.dir, ''))
    end

    def replace_link(src, link)
      return if File.symlink?(link) && File.readlink(link) == src
      raise "'#{link}'がリンクではありません。" if File.exist?(link) && !File.symlink?(link)
      # mix では公開先をほかのアプリと分け合う。kariyon のものではないリンクは上書きしない。
      raise "'#{link}'はkariyonのリンクではありません。" if File.symlink?(link) && !own_link?(link)
      temp = File.join(File.dirname(link), ".#{File.basename(link)}.kariyon-#{Process.pid}")
      File.unlink(temp) if File.symlink?(temp)
      File.symlink(src, temp)
      File.lchown(Environment.uid, Environment.gid, temp)
      File.rename(temp, link)
      @logger.info(action: 'link', source: src, dest: link)
    rescue => e
      @logger.error(error: e, link:)
      raise unless mix_mode?
    end

    def mix_mode?
      return @config['/mix'] == true
    end

    def kariyon?(parent = nil)
      parent ||= dest
      return File.exist?(dot_kariyon(parent))
    end

    # 証明書の確認用のディレクトリ。設定（well_known_dir）にあればそれを使い、
    # 無ければ公開先から、kariyonでもリンクでもないディレクトリを1つ探す。
    def well_known_dir
      return configured_well_known_dir if configured_well_known_dir
      dirs = Dir.glob(File.join(dest_root, '*')).select {|f| File.directory?(f)}
      dirs.reject! {|f| File.symlink?(f)}
      dirs.reject! {|f| kariyon?(f)}
      raise "'#{dest_root}'内に対象ディレクトリが複数あります。" if 1 < dirs.count
      raise "'#{dest_root}'内に対象ディレクトリがありません。" if dirs.none?
      dir = File.join(dirs.first, 'www/.well-known')
      raise "'#{dir}'がありません。" unless File.exist?(dir)
      return dir
    rescue => e
      @logger.error(error: e)
      exit 1
    end

    def configured_well_known_dir
      dir = @config['/well_known_dir']
      raise "'#{dir}'がありません。" unless File.exist?(dir)
      return dir
    rescue Ginseng::ConfigError
      return nil
    end

    def dest_root
      case Environment.platform
      when :free_bsd
        return '/usr/local/www/apache24/data'
      else
        raise "#{Environment.platform}は未対応です。"
      end
    end

    def dest
      return File.join(dest_root, Environment.name, 'www') if mix_mode?
      return File.join(dest_root, Environment.name)
    end

    def dot_kariyon(parent = nil)
      parent ||= dest
      return File.join(parent, '.kariyon')
    end

    # 予測できる名前で /tmp に置くと、root の cron が他人の張ったリンクを辿って書いてしまう。
    # だからサイトの作業ツリーの tmp/ に置く（持ち主はサイトのアカウントで、もとから root 同等）。
    # ほかのアカウントには開かせない（lock を握って切り替えを止められるため）。
    def tmp_dir
      dir = File.join(Environment.dir, 'tmp')
      unless File.directory?(dir)
        Dir.mkdir(dir, 0o700)
        File.chown(Environment.uid, Environment.gid, dir)
      end
      File.chmod(0o700, dir) unless (File.stat(dir).mode & 0o777) == 0o700
      return dir
    end

    # 毎分の切り替えと rake の作業で同じ lock を使う（#318）。
    def lock
      @lock ||= Lock.new(tmp_dir)
      return @lock
    end

    def session_path
      return File.join(tmp_dir, 'session.json')
    end

    def session
      return {} unless File.readable?(session_path)
      return JSON.parse(File.read(session_path))
    end

    # 切り替えたと認めてよい遅れ。これを超えたら error で残す（#306）。
    DELAY_LIMIT = 60

    # root の cron が書いたままだと root の 644 になり、サイトのアカウントで流す rake が書けない（#321）。
    # root で書いたときは、tmp_dir と同じくサイトのアカウントの持ち物に戻す。
    def session=(values)
      prev = session['recent']
      File.write(session_path, values.to_json)
      File.chown(Environment.uid, Environment.gid, session_path) if Process.uid.zero?
      @switched = !prev.nil? && !session['recent'].nil? && prev < session['recent']
    rescue => e
      @logger.error(error: e)
    end

    # 切り替えの通知。⚠ lock の外で呼ぶ（#317）。sendmail が固まっても、止まるのはこの回のプロセスだけで、
    # 後の切り替えは止まらない（Timeout では止められない。popen のブロックは子の終わりを待つ）。
    def notify_switch
      return unless @switched
      mailer = Mailer.new
      mailer.subject = "#{Environment.name} フォルダの切り替え"
      mailer.body = "#{real_root} に切り替えました。"
      mailer.deliver
    rescue => e
      @logger.error(action: 'notify', error: e, class: e.class.to_s)
    end

    # 予定の時刻（フォルダ名）から、実際に切り替えた時刻までの遅れを残す。
    def log_delay(scheduled, now = Time.now)
      delay = (now - scheduled).round
      entry = {action: 'switch', scheduled: scheduled.to_s, actual: now.to_s, delay:}
      return @logger.info(entry) if delay <= DELAY_LIMIT
      @logger.error(entry.merge(error: "切り替えが#{delay}秒遅れました。"))
    end

    def root_alias
      return File.join(dest, 'www')
    end

    def real_root
      unless @real_root
        if recent
          @real_root = File.join(Environment.dir, 'htdocs', recent.strftime(TIME_FORMAT))
        else
          @real_root = File.join(Environment.dir, 'htdocs', Time.now.strftime(TIME_FORMAT))
          Dir.mkdir(@real_root)
          File.chown(Environment.uid, Environment.gid, @real_root)
        end
      end
      return @real_root
    end

    def recent
      unless @recent
        dirs = Dir.glob(File.join(Environment.dir, 'htdocs/*')).select {|d| File.directory?(d)}
        dirs.clone.each do |d|
          Time.parse(File.basename(d))
        rescue ArgumentError
          dirs.delete(d)
          @logger.error(error: 'invalid folder name', path: d)
        end
        dirs = dirs.map {|d| Time.parse(File.basename(d))}
        @recent = dirs.select {|d| d <= Time.now}.max
      end
      return @recent
    end
  end
end
