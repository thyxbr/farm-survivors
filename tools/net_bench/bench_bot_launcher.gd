extends Node
## Cena de entrada do cliente de medição: põe o bench_bot.gd na raiz (ele sobrevive à troca de cena para o mundo).


func _ready() -> void:
	get_tree().root.add_child.call_deferred(load("res://tools/net_bench/bench_bot.gd").new())
