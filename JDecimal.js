// @ts-ignore
let Decimal = require("decimal.js") ;

class JDecimal{
    decimal;
    constructor(leftNum) {
        Decimal.set({
            rounding: Decimal.ROUND_DOWN,
            precision: 100,
            toExpPos:100
        })
        this.decimal = new Decimal(leftNum.toString());
    }

    static from(leftNum){
        return new JDecimal(leftNum)
    }

    toDecimal(decimal){
        let ten = new Decimal(10)
        this.decimal = this.decimal.div(ten.pow(decimal))
        return this;
    }

    add(rightNum){
        this.decimal = this.decimal.add(rightNum);
        return this;
    }

    sub(rightNum){
        this.decimal = this.decimal.sub(rightNum);
        return this;
    }

    div(rightNum){
        this.decimal = this.decimal.div(rightNum);
        return this;
    }

    mul(rightNum){
        this.decimal = this.decimal.mul(rightNum);
        return this;
    }

    pow(rightNum){
        this.decimal = this.decimal.pow(rightNum);
        return this;
    }

    mulPow10(rightNum){
        let ten = new Decimal(10)
        this.decimal = this.decimal.mul(ten.pow(rightNum));
        return this;
    }

    divPow10(rightNum){
        let ten = new Decimal(10)
        this.decimal = this.decimal.div(ten.pow(rightNum));
        return this;
    }

    isZero(){
        return this.decimal.isZero();
    }

    lt(rightNum){
        return this.decimal.lessThan(rightNum);
    }
    lte(rightNum){
        return this.decimal.lessThanOrEqualTo(rightNum);
    }
    gt(rightNum){
        return this.decimal.greaterThan(rightNum);
    }
    gte(rightNum){
        return this.decimal.greaterThanOrEqualTo(rightNum);
    }
    eq(rightNum){
        return this.decimal.equals(rightNum);
    }

    toString(scale=18){
        return this.decimal.toDP(scale);
    }

    /**
     *  末尾截断 只舍不入 不保存末尾0
     * @param scale
     * @returns {number}
     */
    toNumber(scale=18){
        return this.decimal.toDP(scale).toNumber();
    }

    /**
     *  末尾截断 只舍不入  返回字符串
     * @param scale
     * @returns {string}
     */
    toFixed(scale=18){
        return this.decimal.toFixed(scale);
    }

    /**
     *  去掉末尾的0
     * @param scale
     * @returns {string}
     */
    toDP(scale=18){
        return this.decimal.toDP(scale).toString();
    }

    toShow(scale=18){
        let realNum = this.decimal.toDP(scale).toString();
        let split = realNum.split(".")
        if(split.length < 2){
            return `${split[0]}.00`;
        }
        let header = split[0]
        let footer = split[1]
        console.log("toShow",footer,JDecimal.from(footer).isZero())
        if(JDecimal.from(footer).isZero()){
            return `${header}.00`;
        }
        const match = footer.match(/^0*/);
        let zeroLength = match ? match[0].length : 0;
        if(zeroLength >= 4){
            let realFoot = footer.substring(zeroLength);
            realFoot = realFoot.length > 4 ?realFoot.substring(0,4):realFoot;
            return `${header}.{${zeroLength}}${realFoot}`;
        }else{
            footer = footer.length > 4 ?footer.substring(0,4):footer;
            return `${header}.${footer}`;
        }
    }
}
module.exports = JDecimal;
