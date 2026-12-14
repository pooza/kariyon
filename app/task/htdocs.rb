namespace :kariyon do
  namespace :htdocs do
    # 毎分の切り替えと同じ lock を取る（#318）。公開先を消してから作り直す間に、切り替えが割り込まない。
    # ⚠ :clean と :create を前提のタスクにしない。lock がタスクごとに切れて、間に切り替えが入る
    desc 'recreate htdocs'
    task :init do
      deployer = Kariyon::Deployer.instance
      deployer.lock.synchronize do
        deployer.clean
        deployer.create
      end
    end

    desc 'clear htdocs'
    task :clean do
      Kariyon::Deployer.instance.then {|d| d.lock.synchronize {d.clean}}
    end

    desc 'create htdocs link'
    task :create do
      Kariyon::Deployer.instance.then {|d| d.lock.synchronize {d.create}}
    end

    desc 'update htdocs link'
    task :update do
      Kariyon::Deployer.instance.then {|d| d.lock.synchronize {d.update}}
    end
  end
end
